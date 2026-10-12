#!/usr/bin/env bash
# OkIM 一键安装部署启动。
#
# 用法（仓库根目录）：
#   sudo ./deploy/install.sh                     # 自动选模式（有 docker 走 docker）
#   sudo ./deploy/install.sh --mode docker       # Docker 全栈 + systemd 托管
#   sudo ./deploy/install.sh --mode native       # 基础设施容器化 + Java 服务裸跑 systemd
#   ./deploy/install.sh --skip-build             # 跳过镜像/构建（复用已有产物）
#
# 完成后：
#   docker 模式  → systemctl start/stop okim   管理整个栈
#   native 模式  → systemctl start/stop okim.target（每个服务 okim-<name>.service）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEPLOY="$ROOT/deploy"
MODE=auto; SKIP_BUILD=0
while [ $# -gt 0 ]; do
  case "$1" in
    --mode) MODE="$2"; shift 2;;
    --skip-build) SKIP_BUILD=1; shift;;
    *) echo "未知参数 $1"; exit 1;;
  esac
done

command -v openssl >/dev/null || { echo "缺少 openssl"; exit 1; }

# ---------- 资源体检：小内存主机自动建 swap（Maven 构建高峰会顶爆 7G 级内存） ----------
if [ "$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)" -lt 8 ] && \
   [ "$(awk '/SwapTotal/{print $2}' /proc/meminfo)" -eq 0 ] && [ ! -f /home/okim-swap ]; then
  echo "检测到内存 <8G 且无 swap——创建 4G swap（Maven 构建高峰防顶爆）"
  mkdir -p /home && fallocate -l 4G /home/okim-swap && chmod 600 /home/okim-swap
  mkswap /home/okim-swap >/dev/null && swapon /home/okim-swap
  grep -q okim-swap /etc/fstab 2>/dev/null || echo '/home/okim-swap none swap sw 0 0' >> /etc/fstab
fi

# ---------- 生成 .env（已存在则沿用） ----------
if [ ! -f "$DEPLOY/.env" ]; then
  cp "$DEPLOY/env.example" "$DEPLOY/.env"
  inject() { # 键 值
    sed -i.bak "s|^$1=.*|$1=$2|" "$DEPLOY/.env" && rm -f "$DEPLOY/.env.bak"
  }
  inject OKIM_INTERNAL_KEY      "$(openssl rand -hex 24)"
  inject OKIM_GRPC_INTERNAL_KEY "$(openssl rand -hex 24)"
  inject OKIM_PRESSURE_TEST_KEY "$(openssl rand -hex 24)"
  chmod 600 "$DEPLOY/.env"
  echo "已生成 $DEPLOY/.env（三把服务间密钥已随机化）"
else
  echo "沿用已有 $DEPLOY/.env"
fi
set -a; . "$DEPLOY/.env"; set +a

# ---------- 模式决策 ----------
if [ "$MODE" = auto ]; then
  if command -v docker >/dev/null && docker info >/dev/null 2>&1; then MODE=docker; else MODE=native; fi
  echo "自动选择模式: $MODE"
fi

register_systemd_docker() {
  command -v systemctl >/dev/null || { echo "(无 systemd，跳过注册，docker compose 手工管理)"; return 0; }
  cat > /etc/systemd/system/okim.service <<EOF
[Unit]
Description=OkIM all-in-one (docker compose)
After=network-online.target docker.service
Wants=network-online.target docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$ROOT
ExecStart=docker compose -p okim --env-file $DEPLOY/.env -f $DEPLOY/docker-compose.okim.yml up -d
ExecStop=docker compose -p okim --env-file $DEPLOY/.env -f $DEPLOY/docker-compose.okim.yml down

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload && systemctl enable okim >/dev/null
  echo "已注册 systemd: systemctl start|stop okim"
}

port_wait() { # 端口 次数
  local i=0
  until (echo >/dev/tcp/127.0.0.1/$1) >/dev/null 2>&1; do
    i=$((i+1)); [ $i -gt "${2:-60}" ] && { echo "等待端口 $1 超时"; return 1; }
    sleep 3
  done
}

# ============================================================ docker 模式
do_docker() {
  docker compose -f "$DEPLOY/docker-compose.okim.yml" config -q
  if [ "$SKIP_BUILD" = 0 ]; then "$ROOT/build-images.sh"; else echo "跳过镜像构建"; fi
  echo "=== 启动全栈（基础设施 → 种子/初始化 → 应用 → nginx）==="
  docker compose -p okim --env-file "$DEPLOY/.env" -f "$DEPLOY/docker-compose.okim.yml" up -d
  echo -n "等待入口端口 ${OKIM_HTTP_PORT:-8090}... "
  port_wait "${OKIM_HTTP_PORT:-8090}" 60 && echo "已监听"
  docker compose -p okim -f "$DEPLOY/docker-compose.okim.yml" ps --format 'table {{.Name}}\t{{.Status}}' 2>/dev/null || \
    docker compose -p okim -f "$DEPLOY/docker-compose.okim.yml" ps
  register_systemd_docker
  echo
  echo "OkIM 启动完成 ✓"
  echo "  入口        http://127.0.0.1:${OKIM_HTTP_PORT:-8090}"
  echo "  管理命令    systemctl start|stop okim"
  echo "  日志        $DEPLOY/logs/ 与 docker logs okim-<服务>"
  echo "  验收提示    真机 App 连 ws://${OKIM_HOST_IP}:${OKIM_HTTP_PORT}（.env 里 OKIM_HOST_IP 填本机局域网 IP）"
}

# ============================================================ native 模式
do_native() {
  command -v java >/dev/null || { echo "native 模式需要 JDK 21"; exit 1; }
  command -v mvn >/dev/null || { echo "native 模式需要 Maven"; exit 1; }
  command -v docker >/dev/null || { echo "native 模式仍需 docker 承载基础设施"; exit 1; }

  echo "=== 1/4 启动基础设施（端口发布到 127.0.0.1）==="
  docker compose -p okim-native --env-file "$DEPLOY/.env" -f "$DEPLOY/docker-compose.infra-host.yml" up -d
  for p in 8848 3306 6379 27017 9876 9000 9200; do port_wait $p 40 || true; done
  echo "=== 2/4 导入 Nacos 种子 ==="
  "$DEPLOY/import-nacos-seeds.sh"
  [ "$SKIP_BUILD" = 1 ] || mvn -q -f "$ROOT/xzll-im-server/pom.xml" package -DskipTests
  echo "=== 3/4 安装服务到 /opt/okim 并注册 systemd ==="
  local_impl_install
  systemctl daemon-reload
  systemctl enable --now okim.target
  echo "=== 4/4 完成 ✓  管理命令：systemctl start|stop okim.target；单服务 systemctl restart okim-gateway 等 ==="
}

# native 安装实现（独立函数便于阅读）
local_impl_install() {
  install -d -m 755 /opt/okim
  install_unit() { # 名称 jar路径 附加env行
    local name="$1" jar="$2"; shift 2
    install -d -m 755 "/opt/okim/$name"
    install -m 644 "$jar" "/opt/okim/$name/app.jar"
    {
      echo "NACOS_USERNAME=nacos"
      echo "SPRING_CLOUD_NACOS_DISCOVERY_SERVER_ADDR=127.0.0.1:8848"
      echo "OKIM_INTERNAL_KEY=$OKIM_INTERNAL_KEY"
      for kv in "$@"; do echo "$kv"; done
    } > "/opt/okim/$name/app.env"
    chmod 600 "/opt/okim/$name/app.env"
    sed "s/%i/$name/g" "$DEPLOY/native/okim-service.template" > /etc/systemd/system/okim-$name.service
  }
  S="$ROOT/xzll-im-server"
  install_unit gateway    "$(ls -t $S/im-gateway/target/im-gateway*.jar | head -1)"
  install_unit auth       "$(ls -t $S/im-auth/target/im-auth*.jar | head -1)"          "OKIM_PRESSURE_TEST_KEY=$OKIM_PRESSURE_TEST_KEY"
  install_unit business   "$(ls -t $S/im-business/im-business-service/target/im-business*.jar | head -1)" "NACOS_SERVER_ADDR=127.0.0.1:8848" "IM_CONNECT_ACK_EARLY_ACK_ENABLED=true"
  install_unit connect    "$(ls -t $S/im-connect/im-connect-service/target/im-connect*.jar | head -1)"   "SPRING_CLOUD_NACOS_DISCOVERY_NAMESPACE=${OKIM_NACOS_NAMESPACE:-okim_id}" "GRPC_INTERNAL_KEY=$OKIM_GRPC_INTERNAL_KEY"
  install_unit social     "$(ls -t $S/im-social/im-social-service/target/im-social*.jar | head -1)"
  install_unit console    "$(ls -t $S/im-console/im-console-service/target/im-console*.jar | head -1)"
  install_unit data-sync  "$(ls -t $S/im-data-sync/target/im-data-sync*.jar | head -1)"
  cp "$DEPLOY/native/okim.target" /etc/systemd/system/okim.target
}

case "$MODE" in
  docker) do_docker;;
  native) do_native;;
  *) echo "未知模式 $MODE"; exit 1;;
esac
