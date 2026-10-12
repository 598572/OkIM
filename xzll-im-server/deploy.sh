#!/bin/bash

# ========================================
# xzll-im 一键部署脚本（本地执行）
# ========================================
# 流程: SCP上传代码 → 远程Maven打包 → 远程Docker Compose部署
#
# 用法: ./deploy.sh <命令> [服务名]
#   ./deploy.sh full              全流程（上传→打包→部署所有）
#   ./deploy.sh full im-social    全流程，仅部署 im-social
#   ./deploy.sh upload            仅上传代码
#   ./deploy.sh build             远程打包+部署所有
#   ./deploy.sh build im-social   远程打包，仅部署 im-social
#   ./deploy.sh restart           重启所有容器
#   ./deploy.sh restart im-social 仅重启 im-social
#   ./deploy.sh status            查看容器状态
#   ./deploy.sh logs              查看所有日志
#   ./deploy.sh logs im-social    查看 im-social 日志
#
# 可用服务名: im-gateway, im-auth, im-business, im-connect, im-console, im-data-sync, im-social
# ========================================

set -e

# ========== 服务器配置 ==========
SERVER_USER="root"
SERVER_HOST="${SERVER_HOST:-192.168.1.131}"
SERVER_PORT="22"
# 远程项目目录
REMOTE_DIR="/home/hzz/im/xzll-im"
# Maven profile: dev / test / prod
PROFILE="${PROFILE:-test}"

# ========== im-connect 部署加固（2026-09-26 事故加固）==========
# 事故：132 裸 redis 晚起 6s → im-connect 的 Redisson fail-fast → Spring 启动失败，
# Netty 未绑 10001 但 JVM 残留线程不退出 → 容器假活 Up → nginx /websocket 502 全天。
DEPLOY_WAIT_REDIS="${DEPLOY_WAIT_REDIS:-192.168.1.132:6379}"  # connect 依赖的 Redis（nacos imConnect 实配；换环境用环境变量覆盖）
CONNECT_WS_PORT="${CONNECT_WS_PORT:-10001}"                   # Netty WS 监听端口（自愈判据）

# ========== CH08 集群拓扑（cluster 命令用；多实例必须逐机部署）==========
# 2026-09-17 v3 基线：connect 单实例@131、business 单实例@132；auth/gateway 随 connect 在 131
CLUSTER_HOST_131="im-connect im-auth im-gateway"
CLUSTER_HOST_132="im-business"

# ========== 部署三条铁律（2026-09-17 作者强调，勿省）==========
# ① 编译+部署同行：`build` 会远程 Maven 打包，`restart` 只重启容器不打新包
#    —— 只 restart 不 build = 新代码不生效；只 build 不 upload = 打的是服务器上的旧源码。
# ② 看 IP：SERVER_HOST 默认 131；business 在 132 → 必须 SERVER_HOST=192.168.1.132 再跑一次。
# ③ 多实例逐机部署：每台机各自 upload（rsync --delete 覆盖该机代码+compose）+ build + deploy。
banner() {
    echo -e "\033[0;36m──────────────────────────────────────────────\033[0m"
    echo -e "\033[0;36m 部署目标: ${SERVER_USER}@${SERVER_HOST}  服务: ${1:-全部}   profile: ${PROFILE}\033[0m"
    echo -e "\033[0;33m 铁律: 编译+部署同行 | 看 IP（business=132）| 多实例逐机跑 | 只 restart 不编译=白干\033[0m"
    echo -e "\033[0;36m──────────────────────────────────────────────\033[0m"
}

# 部署后打印关键容器 JVM 指纹（对齐 CH08 v3 冻结基线；异常时醒目提示）
step_jvm_fingerprint() {
    local host="${1:-${SERVER_HOST}}"
    echo -e "\033[0;36m──── JVM 指纹（${host}）────\033[0m"
    ssh -p ${SERVER_PORT} -o ConnectTimeout=8 ${SERVER_USER}@${host} '
      for c in im-connect im-business im-gateway im-auth; do
        if docker ps --format "{{.Names}}" | grep -qx "$c"; then
          opts=$(docker inspect "$c" --format "{{range .Config.Env}}{{println .}}{{end}}" | grep "^JAVA_OPTS" | grep -oE "\-Xms[0-9a-z]+|\-Xmx[0-9a-z]+|MaxDirectMemorySize=[0-9a-z]+|Use[A-Za-z0-9]+GC" | tr "\n" " ")
          echo "  $c: $opts"
        fi
      done' 2>/dev/null || echo "  (指纹获取失败，检查 ssh)"
}

# 本地项目根目录
LOCAL_DIR="$(cd "$(dirname "$0")" && pwd)"

# SCP 排除项（减少上传体积）
EXCLUDES=(
    --exclude='target/'
    --exclude='.git/'
    --exclude='.idea/'
    --exclude='*.iml'
    --exclude='.DS_Store'
    --exclude='.env.ch09'
    --exclude='.env.ch09.*'
    --exclude='node_modules/'
    --exclude='logs/'
    --exclude='*.log'
        --exclude='*.jar' \
        --exclude='scripts/.nacos.env' \
        --exclude='scripts/.nacos-backups/'
    --exclude='.vscode/'
    --exclude='.claude/'
    --exclude='deprecated/'
    --exclude='.env'
    --exclude='im-stress-gatling/'
    --exclude='im-console-web/node_modules/'
)

VALID_SERVICES="im-gateway im-auth im-business im-connect im-console im-data-sync im-social"

# 获取服务对应的 Maven 模块路径（用于 -pl 定向构建）
get_maven_module() {
    case "$1" in
        im-gateway)   echo "im-gateway" ;;
        im-auth)      echo "im-auth" ;;
        im-business)  echo "im-business/im-business-service" ;;
        im-connect)   echo "im-connect/im-connect-service" ;;
        im-console)   echo "im-console/im-console-service" ;;
        im-data-sync) echo "im-data-sync" ;;
        im-social)    echo "im-social/im-social-service" ;;
    esac
}

# 获取服务对应的 jar 拷贝命令
get_copy_cmd() {
    case "$1" in
        im-gateway)   echo "cp -f im-gateway/target/im-gateway.jar im-gateway/src/main/resources/" ;;
        im-auth)      echo "cp -f im-auth/target/im-auth.jar im-auth/src/main/resources/" ;;
        im-business)  echo "cp -f im-business/im-business-service/target/im-business-service.jar im-business/im-business-service/src/main/resources/" ;;
        im-connect)   echo "cp -f im-connect/im-connect-service/target/im-connect-service.jar im-connect/im-connect-service/src/main/resources/" ;;
        im-console)   echo "cp -f im-console/im-console-service/target/im-console-service.jar im-console/im-console-service/src/main/resources/" ;;
        im-data-sync) echo "cp -f im-data-sync/target/im-data-sync.jar im-data-sync/src/main/resources/" ;;
        im-social)    echo "cp -f im-social/im-social-service/target/im-social-service.jar im-social/im-social-service/src/main/resources/" ;;
    esac
}

# 颜色
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

log()  { echo -e "${GREEN}[INFO]${NC}  $(date '+%H:%M:%S') $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC}  $(date '+%H:%M:%S') $1"; }
err()  { echo -e "${RED}[ERROR]${NC} $(date '+%H:%M:%S') $1"; exit 1; }

# 远程执行命令的封装
remote() {
    ssh -p ${SERVER_PORT} ${SERVER_USER}@${SERVER_HOST} "$@"
}

# 校验服务名
validate_service() {
    local svc="$1"
    for s in ${VALID_SERVICES}; do
        [[ "${svc}" == "${s}" ]] && return 0
    done
    err "无效的服务名: ${svc}\n可用服务: ${VALID_SERVICES}"
}

# ========== 步骤函数 ==========

step_check_ssh() {
    log "检查 SSH 连接 ${SERVER_USER}@${SERVER_HOST}:${SERVER_PORT} ..."
    if ! ssh -p ${SERVER_PORT} -o ConnectTimeout=5 ${SERVER_USER}@${SERVER_HOST} "echo ok" > /dev/null 2>&1; then
        err "SSH 连接失败，请检查网络或密钥配置"
    fi
    log "SSH 连接正常"
}

step_upload() {
    log "上传代码到 ${SERVER_HOST}:${REMOTE_DIR} ..."

    # 远程创建目录
    remote "mkdir -p ${REMOTE_DIR}"

    # rsync 增量同步
    rsync -avz --delete \
        -e "ssh -p ${SERVER_PORT}" \
        "${EXCLUDES[@]}" \
        "${LOCAL_DIR}/" \
        "${SERVER_USER}@${SERVER_HOST}:${REMOTE_DIR}/"

    log "代码上传完成"
}

step_adapt_compose_for_host() {
    # 132 是分担实例：im-business 需注册本机 IP。deploy.sh 的 compose 默认 DISCOVERY_IP 全 131，
    # rsync --delete 上传会覆盖 132 上手动改好的配置 → nacos 里 imBusiness 出现同 IP(131) 双实例。
    # 只在目标是 132 时适配 im-business 服务块内那一行 DISCOVERY_IP；其它服务（im-connect 等
    # 不注册 nacos）不动。
    if [[ "${SERVER_HOST}" == "192.168.1.132" ]]; then
        log "适配 ${SERVER_HOST}: im-business DISCOVERY_IP → 192.168.1.132"
        remote "cd ${REMOTE_DIR} && \
            LINE=\$(awk '/^  im-business:/{f=1; next} f && /SPRING_CLOUD_NACOS_DISCOVERY_IP=/{print NR; exit} f && /^  [a-z]/{f=0}' docker-compose.yml) && \
            if [ -n \"\${LINE}\" ]; then \
                sed -i \"\${LINE}s/192.168.1.131/192.168.1.132/\" docker-compose.yml && \
                echo \"compose 已适配 im-business 第\${LINE}行: \$(sed -n \"\${LINE}p\" docker-compose.yml)\"; \
            else \
                echo 'WARN: 未找到 im-business 的 DISCOVERY_IP，跳过适配'; \
            fi"
    fi
}

step_remote_build() {
    local target="$1"

    if [[ -n "${target}" ]]; then
        log "远程 Maven 打包 (profile: ${PROFILE}, 仅 ${target}) ..."
    else
        log "远程 Maven 打包 (profile: ${PROFILE}) ..."
    fi

    # 远程 Maven 和 JDK 路径（优先使用安装版本，避免系统自带旧版本）
    MAVEN_CMD="/home/hzz/maven/apache-maven-3.9.9/bin/mvn"
    JAVA_HOME="/home/hzz/jdk/jdk-21"

    local mvn_args="clean package -P ${PROFILE} -DskipTests -T 4"

    # 指定服务时，只构建对应模块（-pl 指定模块，-am 同时构建依赖）
    if [[ -n "${target}" ]]; then
        local module=$(get_maven_module "${target}")
        mvn_args="${mvn_args} -pl ${module} -am"
    fi

    remote "cd ${REMOTE_DIR} && \
        ${JAVA_HOME:+export JAVA_HOME=${JAVA_HOME} &&} \
        ${JAVA_HOME:+export PATH=${JAVA_HOME}/bin:\$PATH &&} \
        ${MAVEN_CMD} ${mvn_args}" \
    || err "远程 Maven 打包失败！"

    log "远程打包完成"
}

step_remote_copy_jars() {
    local target="$1"

    if [[ -n "${target}" ]]; then
        # 只拷贝指定服务的 jar
        local copy_cmd=$(get_copy_cmd "${target}")
        log "远程拷贝 JAR: ${target} ..."
        remote "cd ${REMOTE_DIR} && ${copy_cmd} 2>/dev/null; echo 'JAR 拷贝完成'"
    else
        log "远程拷贝所有 JAR 到 Dockerfile 目录 ..."
        remote "cd ${REMOTE_DIR} && \
            cp -f im-gateway/target/im-gateway.jar im-gateway/src/main/resources/ 2>/dev/null; \
            cp -f im-auth/target/im-auth.jar im-auth/src/main/resources/ 2>/dev/null; \
            cp -f im-business/im-business-service/target/im-business-service.jar im-business/im-business-service/src/main/resources/ 2>/dev/null; \
            cp -f im-connect/im-connect-service/target/im-connect-service.jar im-connect/im-connect-service/src/main/resources/ 2>/dev/null; \
            cp -f im-console/im-console-service/target/im-console-service.jar im-console/im-console-service/src/main/resources/ 2>/dev/null; \
            cp -f im-data-sync/target/im-data-sync.jar im-data-sync/src/main/resources/ 2>/dev/null; \
            cp -f im-social/im-social-service/target/im-social-service.jar im-social/im-social-service/src/main/resources/ 2>/dev/null; \
            echo 'JAR 拷贝完成'"
    fi

    log "远程 JAR 拷贝完成"
}

step_remote_deploy() {
    local target="$1"

    # 部署前依赖探测：im-connect 对 Redis fail-fast（2026-09-26 事故），先等 Redis 就绪再起容器
    if [[ -z "${target}" || "${target}" == "im-connect" ]]; then
        step_wait_redis_ready
    fi

    if [[ -n "${target}" ]]; then
        log "远程部署单个服务: ${target} ..."
        remote "cd ${REMOTE_DIR} && \
            docker compose --env-file .env.ch09 up -d --build --no-deps ${target} && \
            echo 'Docker Compose 单服务部署完成'"
    else
        log "远程 Docker Compose 全量部署 ..."
        remote "cd ${REMOTE_DIR} && \
            docker compose --env-file .env.ch09 down && \
            docker compose --env-file .env.ch09 up -d --build && \
            echo 'Docker Compose 启动完成'"
    fi

    log "等待容器启动 (10s) ..."
    sleep 10

    # 部署后自愈：im-connect 必须真正监听 WS 端口（假活容器会在这一步被抓出来）
    if [[ -z "${target}" || "${target}" == "im-connect" ]]; then
        step_verify_im_connect
    fi
}

step_status() {
    echo ""
    echo -e "${BLUE}========== 容器状态 ==========${NC}"
    remote "cd ${REMOTE_DIR} && docker compose ps"
    echo -e "${BLUE}================================${NC}"
}

step_logs() {
    local target="$1"
    if [[ -n "${target}" ]]; then
        remote "cd ${REMOTE_DIR} && docker compose logs --tail=100 -f ${target}"
    else
        remote "cd ${REMOTE_DIR} && docker compose logs --tail=80 -f"
    fi
}

step_cleanup() {
    log "清理远程 Docker 垃圾 ..."
    remote "docker system prune -f --volumes" 2>/dev/null || true
}

# 在目标机上 TCP 探测 host:port（bash /dev/tcp，单次 3s 超时）
remote_tcp_ok() {
    local addr="$1"
    remote "timeout 3 bash -c 'echo > /dev/tcp/${addr%:*}/${addr#*:}' >/dev/null 2>&1"
}

# 等 Redis 就绪：最多 60s；等不到只告警不硬阻塞（后续由端口自愈兜底）
step_wait_redis_ready() {
    log "等待依赖 Redis(${DEPLOY_WAIT_REDIS}) 就绪 ..."
    local i=0
    while ! remote_tcp_ok "${DEPLOY_WAIT_REDIS}"; do
        i=$((i+1))
        if [[ ${i} -ge 20 ]]; then
            warn "Redis(${DEPLOY_WAIT_REDIS}) 60s 未就绪——继续部署，im-connect 起不来由端口自愈重试"
            return 0
        fi
        sleep 3
    done
    log "Redis(${DEPLOY_WAIT_REDIS}) 就绪"
}

# 部署/重启后验证 im-connect 真正监听 WS 端口；未监听（典型：依赖晚起导致启动失败）则等 Redis 后重启自愈
step_verify_im_connect() {
    # 只在本机真跑了 im-connect 时验证（132 分担机无 connect 容器则跳过）
    if ! remote "docker ps --format '{{.Names}}' | grep -qx im-connect"; then
        return 0
    fi
    log "验证 im-connect 监听 :${CONNECT_WS_PORT} ..."
    local waited=0
    while ! remote "ss -tln | grep -q ':${CONNECT_WS_PORT} '"; do
        waited=$((waited+5))
        if [[ ${waited} -ge 60 ]]; then break; fi
        sleep 5
    done
    if remote "ss -tln | grep -q ':${CONNECT_WS_PORT} '"; then
        log "im-connect 已监听 :${CONNECT_WS_PORT} ✓"
        return 0
    fi
    local retries=2
    for ((n=1; n<=retries; n++)); do
        warn "im-connect 未监听 :${CONNECT_WS_PORT}——自愈第 ${n}/${retries} 次：等 Redis 就绪后重启"
        step_wait_redis_ready
        remote "docker restart im-connect" >/dev/null || err "docker restart im-connect 失败"
        log "已重启 im-connect，等待 45s ..."
        sleep 45
        if remote "ss -tln | grep -q ':${CONNECT_WS_PORT} '"; then
            log "自愈成功：im-connect 已监听 :${CONNECT_WS_PORT} ✓"
            return 0
        fi
    done
    err "自愈 ${retries} 次后 im-connect 仍未监听 :${CONNECT_WS_PORT}——请人工查 docker logs im-connect"
}

# ========== 解析参数 ==========
COMMAND="${1:-full}"
TARGET="${2:-}"

# 校验
if [[ -n "${TARGET}" ]]; then
    validate_service "${TARGET}"
fi

# ========== 主流程 ==========
case "${COMMAND}" in
    cluster)
        log "========== 集群部署（131: ${CLUSTER_HOST_131}；132: ${CLUSTER_HOST_132}）=========="
        log "阶段 1/3：逐机 upload（rsync --delete 覆盖各机代码+compose）"
        SERVER_HOST=192.168.1.131 bash "$0" upload
        SERVER_HOST=192.168.1.132 bash "$0" upload
        log "阶段 2/3：131 编译+部署（${CLUSTER_HOST_131}）"
        for svc in ${CLUSTER_HOST_131}; do
            log "→ 131 / ${svc}"
            SERVER_HOST=192.168.1.131 bash "$0" build "${svc}"
        done
        log "阶段 3/3：132 编译+部署（${CLUSTER_HOST_132}）"
        for svc in ${CLUSTER_HOST_132}; do
            log "→ 132 / ${svc}"
            SERVER_HOST=192.168.1.132 bash "$0" build "${svc}"
        done
        log "集群部署完成，复核 JVM 指纹："
        step_jvm_fingerprint 192.168.1.131
        step_jvm_fingerprint 192.168.1.132
        log "========== 集群部署全部完成 =========="
        ;;
    full)
        banner "${TARGET}"
        if [[ -n "${TARGET}" ]]; then
            echo -e "${CYAN}========== 全流程部署: ${TARGET} ==========${NC}"
        else
            log "========== 全流程部署（所有服务） =========="
        fi
        step_check_ssh
        step_upload
        step_adapt_compose_for_host
        step_cleanup
        step_remote_build "${TARGET}"
        step_remote_copy_jars "${TARGET}"
        step_remote_deploy "${TARGET}"
        step_status
        step_jvm_fingerprint
        log "========== 部署完成 =========="
        ;;
    upload)
        step_check_ssh
        step_upload
        step_adapt_compose_for_host
        ;;
    build)
        banner "${TARGET}"
        if [[ -n "${TARGET}" ]]; then
            echo -e "${CYAN}========== 远程打包+部署: ${TARGET} ==========${NC}"
        else
            log "========== 远程打包+部署（所有服务） =========="
        fi
        step_check_ssh
        step_cleanup
        step_remote_build "${TARGET}"
        step_remote_copy_jars "${TARGET}"
        step_remote_deploy "${TARGET}"
        step_status
        step_jvm_fingerprint
        log "========== 部署完成 =========="
        ;;  
    restart)
        banner "${TARGET}"
        echo -e "\033[0;31m⚠️  restart 只重启容器、不编译不打新包——代码改动请用 build/full/cluster！\033[0m"
        step_check_ssh
        if [[ -n "${TARGET}" ]]; then
            echo -e "${CYAN}========== 远程重启: ${TARGET} ==========${NC}"
        else
            log "========== 远程重启（所有服务） =========="
        fi
        step_remote_deploy "${TARGET}"
        step_status
        ;;
    status)
        step_check_ssh
        step_status
        ;;
    logs)
        step_check_ssh
        step_logs "${TARGET}"
        ;;
    clean)
        step_check_ssh
        step_cleanup
        log "清理完成"
        ;;
    *)
        echo ""
        echo "用法: ./deploy.sh <命令> [服务名]"
        echo ""
        echo "命令:"
        echo "  cluster         一键集群部署（131: connect/auth/gateway + 132: business，逐机 upload→编译→部署）★推荐"
        echo "  full [服务]     全流程: 上传代码 → 远程打包 → Docker部署（编译+部署同行）"
        echo "  upload          仅上传代码到服务器（rsync --delete，会覆盖服务器 compose）"
        echo "  build [服务]    远程打包+部署（不上传；服务器源码须已是最新，否则打旧代码）"
        echo "  restart [服务]  仅重启容器（⚠️ 不编译——代码改动无效）"
        echo "  status          查看容器状态"
        echo "  logs [服务]     查看实时日志"
        echo "  clean           清理远程 Docker 垃圾"
        echo ""
        echo "服务名（可选，不指定则操作所有服务）:"
        echo "  im-gateway  im-auth  im-business  im-connect  im-console  im-data-sync  im-social"
        echo ""
        echo "铁律（2026-09-17）:"
        echo "  ① 改代码必须「编译+部署」一起做（full / cluster / build）——只 restart = 新代码不生效。"
        echo "  ② 看 IP：SERVER_HOST 默认 131；business 跑在 132 → 需要 SERVER_HOST=192.168.1.132 各跑一次（cluster 已自动处理）。"
        echo "  ③ JVM 参数只改仓库里的 docker-compose.yml（代码侧唯一权威）；服务器上手改会被 upload 覆盖。"
        echo ""
        echo "示例:"
        echo "  ./deploy.sh cluster                          # 一次部署全集群（connect+business 都顾上）"
        echo "  SERVER_HOST=192.168.1.132 ./deploy.sh full im-business   # 只部 business（132）"
        echo "  ./deploy.sh build im-connect                 # 131 默认机上编译+部署 connect"
        echo ""
        echo "环境变量:"
        echo "  PROFILE=test        Maven profile（默认 test）"
        echo "  SERVER_HOST=...     目标机（默认 192.168.1.131）"
        echo "  DEPLOY_WAIT_REDIS   im-connect 依赖的 Redis（默认 192.168.1.132:6379，部署前就绪探测+自愈）"
        echo ""
        echo "服务器: ${SERVER_USER}@${SERVER_HOST}:${SERVER_PORT}"
        echo "远程目录: ${REMOTE_DIR}"
        ;;
esac
