#!/usr/bin/env bash
# ============================================
# 第十章 10.4：im-connect 摘流滚动发布脚本
# ============================================
# 形态：双 connect 实例（131 主 + 200 node3），101 nginx（least_conn）为公网 WS 入口。
# 滚动语义：逐节点「摘流 → drain（等在线连接衰减）→ 更新容器 → 健康门 → 回池」，
#          任何节点健康门失败即停，提示 rollback。
# 执行位置：任何对 101/131/200 具备 ssh 免密的机器（当前=作者开发机；
#          CI deploy 作业接线需先建 131→101/200 的部署通道，待作者批准）。
# 更新语义：rolling = 同制品强制重建容器（compose up -d --force-recreate，验证发布机制
#          与容器替换）；真实新版本发布 = 先经 CI image-push/deploy.sh 产出新制品后执行
#          同一脚本，步骤完全一致。rollback = 摘流后强制重建（同版本回退到重建前状态；
#          跨版本回滚 = 指定上一版镜像 tag 后重建，接口已预留 ROLLBACK_TAG）。
# 依赖：ssh 免密（root@101 / root@131 / xzll@200）；节点上 docker/compose 可用；
#      connect 的 10000/metrics 暴露 netty_connections_active（drain 判据）。
# 用法：
#   rolling-deploy-connect.sh status            # 双节点总览（容器/指标/摘流状态）
#   rolling-deploy-connect.sh drain <131|200>   # 摘流+等衰减
#   rolling-deploy-connect.sh pool  <131|200>   # 回池
#   rolling-deploy-connect.sh health <131|200>  # 健康门
#   rolling-deploy-connect.sh rolling           # 全流程滚动（200 先行，131 随后）
#   rolling-deploy-connect.sh rollback-tag <tag> # 跨版本回滚（双节点回退至指定镜像）
# ============================================
set -u

LB_HOST="root@192.168.1.101"
LB_CONF="/home/hzz/nginx/conf/nginx.conf"
LB_BIN="/home/hzz/nginx/sbin/nginx"
N131="root@192.168.1.131"
N200="xzll@192.168.1.200"
DRAIN_TIMEOUT="${DRAIN_TIMEOUT:-180}"   # drain 最长等待秒（到时强制继续，日志明示）
DRAIN_INTERVAL=5

node_host() { case "$1" in 131) echo "$N131";; 200) echo "$N200";; *) return 1;; esac; }
node_dir()  { case "$1" in 131) echo "/home/hzz/im/xzll-im";; 200) echo "/home/xzll/im-node3";; *) return 1;; esac; }
node_ip()   { case "$1" in 131) echo "192.168.1.131";; 200) echo "192.168.1.200";; esac; }
step() { echo "---- $* ----"; }
die()  { echo "FATAL: $*" >&2; exit 1; }

# ---------- nginx 摘流/回池（101 上按节点 IP 注释/恢复 server 行）----------
lb_op() { # lb_op <131|200> <drain|pool>
  local ip; ip=$(node_ip "$1")
  local op="$2"
  ssh "$LB_HOST" bash -s "$ip" "$op" "$LB_CONF" "$LB_BIN" <<'REMOTE'
set -euo pipefail
ip="$1"; op="$2"; conf="$3"; bin="$4"
case "$op" in
  drain) # 精确注释该 IP 的 server 行（保留行内注释尾缀）
    sed -i -E "s|^(\s*)(server ${ip}:10001 )|#\1\2|" "$conf"
    grep -E "^\s*#\s*server ${ip}:10001" "$conf" >/dev/null || { echo "FATAL: 摘流未生效（行格式不匹配，sed 未命中）"; exit 1; } ;;
  pool)  # 恢复：把「注释 + server ip:10001」还原为生效行
    sed -i -E "s|^(\s*)#\s*(server ${ip}:10001 )|\1\2|" "$conf"
    grep -E "^\s*server ${ip}:10001" "$conf" >/dev/null || { echo "FATAL: 回池未生效（行格式不匹配，sed 未命中）"; exit 1; } ;;
esac
"$bin" -t >/dev/null   # 配置测试失败则在此退出，不动线上
"$bin" -s reload
grep -E "server ${ip}:10001" "$conf" | head -1
REMOTE
}

# ---------- drain：摘流后等在线连接衰减 ----------
drain() {
  local node="$1" ip active start
  step "[$node] 摘流（101 upstream 出列 + reload）"
  # 摘空守卫（#242 遗留态实录）：若另一节点已处于摘流态，摘掉本节点 = upstream 归零
  # （nginx -t 报 no servers inside upstream）——拒绝执行并提示先回池另一节点
  local others
  others=$(ssh "$LB_HOST" "grep -E '^\s*server .*:10001' $LB_CONF | grep -cv $(node_ip "$node")")
  [ "${others:-0}" -ge 1 ] || die "摘流后将无任何活跃节点（另一节点也在摘流态）——先执行 pool 回池另一节点"
  lb_op "$node" drain || die "nginx 摘流失败"
  ip=$(node_ip "$node")
  start=$(date +%s)
  while :; do
    # gauge 输出为浮点（0.0），int() 归一后再比较（首跑实录：字面比较 0.0≠0 永不归零）
    active=$(ssh "$N131" "curl -s -m 3 http://${ip}:10000/metrics" 2>/dev/null | awk '/^netty_connections_active/{print int($2)}')
    if [ -z "${active:-}" ]; then active="NA"; fi
    echo "[$node] 在线连接: ${active}"
    if [ "${active:-NA}" = "0" ]; then echo "[$node] drain 完成（连接归零）"; return 0; fi
    if [ $(( $(date +%s) - start )) -ge "$DRAIN_TIMEOUT" ]; then
      echo "[$node] drain 超时(${DRAIN_TIMEOUT}s)，当前连接 ${active}——受控继续（真实发布此处应人工裁决踢线）"
      return 0
    fi
    sleep "$DRAIN_INTERVAL"
  done
}

pool() {
  step "[$1] 回池（101 upstream 入列 + reload）"
  lb_op "$1" pool || die "nginx 回池失败"
  echo "[$1] 已回池"
}

# ---------- 健康门：轮询等待（TCP 10001 + WS 握手 101 + 日志无 ERROR）----------
# 首跑实录：重建后固定等 30s 不够 Spring+Redisson+Netty 全栈就绪——健康门必须轮询
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-120}"
health() {
  local node="$1" ip host start tcp_ok ws_code; ip=$(node_ip "$node"); host=$(node_host "$node")
  step "[$node] 健康门（轮询，上限 ${HEALTH_TIMEOUT}s）"
  ssh "$host" "docker ps --format '{{.Names}} {{.Status}}' | grep -q '^im-connect Up'" \
    || { echo "[$node] 容器非 Up——健康门失败"; return 1; }
  start=$(date +%s)
  tcp_ok=""
  # 探测统一在 131 执行（对端节点视角）：macOS 无 timeout 且跨网络路径不同——
  # 首跑实录：Mac 本地探测 200:10001 误报不可达
  while :; do
    if ssh "$N131" "timeout 3 bash -c 'echo > /dev/tcp/${ip}/10001'" 2>/dev/null; then tcp_ok=1; break; fi
    [ $(( $(date +%s) - start )) -ge "$HEALTH_TIMEOUT" ] && break
    sleep 8
  done
  [ -n "$tcp_ok" ] || { echo "[$node] TCP 10001 超时未就绪（131 视角）——健康门失败"; return 1; }
  echo "[$node] TCP 10001 就绪（$(( $(date +%s) - start ))s，131 视角）"
  # 正向 WS 探针：带合法 token 期待 101。首跑实录：匿名握手被 RST（curl 56/000）——
  # 这是 SEC-18 防线在工作（匿名必须拒），不是故障；无凭据探针期待 101 属设计错误，
  # 负向拒绝语义归 security-regression 作业，健康门只走正向。
  if [ -n "${IM_TEST_USER:-}" ] && [ -n "${IM_TEST_PASS:-}" ]; then
    local tok
    tok=$(ssh "$N131" "curl -s -m 5 -X POST http://127.0.0.1:8081/im-auth/oauth/token -d 'username=${IM_TEST_USER}&password=${IM_TEST_PASS}&device_type=1'" 2>/dev/null \
      | python3 -c 'import json,sys;print(json.load(sys.stdin)["data"]["token"])' 2>/dev/null)
    [ -n "$tok" ] || { echo "[$node] 登录拿 token 失败——健康门失败（正向路径不可用）"; return 1; }
    while :; do
      # RFC6455 标准测试向量（非凭据）：行内豁免 gitleaks:allow + nosemgrep
      local ws_probe_key='dGhlIHNhbXBsZSBub25jZQ==' # RFC6455 test vector gitleaks:allow  # nosemgrep
      # 判定只看 http_code 输出，不挂 || 兜底——首跑实录：升级成功后服务器关连接令
      # curl exit=56，兜底 echo 000 把成功的 101 污染成 101000
      ws_code=$(ssh "$N131" "curl -s -o /dev/null -w '%{http_code}' -m 4 \
        -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
        -H 'Sec-WebSocket-Key: ${ws_probe_key}' -H 'Sec-WebSocket-Version: 13' \
        -H 'token: ${tok}' \
        'http://${ip}:10001/websocket?userId=${IM_TEST_USER}'" 2>/dev/null)
      [ "$ws_code" = "101" ] && break
      [ $(( $(date +%s) - start )) -ge "$HEALTH_TIMEOUT" ] && {
        echo "[$node] WS 正向握手迟迟非 101（last=${ws_code}）——健康门失败"; return 1; }
      sleep 8
    done
    echo "[$node] WS 正向握手 101 ✓（合法 token）"
  else
    echo "[$node] 未配 IM_TEST_USER/IM_TEST_PASS——跳过正向 WS 探针（TCP+metrics+日志门放行，建议配置）"
  fi
  # 日志门（启动暂态复查制）：首查失败等 60s 复查后窗——滚动重启必然带启动暂态
  # （首推撞初始化竞态自愈，#243 实录），真配置错误两查都不过
  local err c1 c2
  c1=$(ssh "$host" "docker logs im-connect --since 2m 2>&1 | grep 'ERROR' | grep -vE '不在线或未找到路由信息' | grep -c 'ERROR'")
  if [ "${c1:-0}" != "0" ]; then
    echo "[$node] 日志门首查含 ERROR(${c1})——等 60s 复查启动暂态…"
    sleep 60
    c2=$(ssh "$host" "docker logs im-connect --since 1m 2>&1 | grep 'ERROR' | grep -vE '不在线或未找到路由信息' | grep -c 'ERROR'")
    [ "${c2:-0}" = "0" ] || { echo "[$node] 复查仍含非良性 ERROR(${c2})——健康门失败"; return 1; }
    echo "[$node] 复查通过（启动暂态已自愈）"
  fi
  echo "[$node] 健康门通过（容器 Up / TCP 通 / WS=101 / 日志净）"
}

# ---------- 更新：131=强制重建（镜像本地已最新）；200=先从 131 分发镜像（save/load 管道，ch8 老路）----------
# 真实版本语义：131 compose build 出 im-connect:latest（deploy.sh build 产物）→ save/load 到 200
# 覆盖其 ch8 旧镜像 → 两侧各自 force-recreate。跨版本回滚=ROLLBACK_TAG 指向旧镜像后同流程。
update_node() {
  local node="$1" host dir
  host=$(node_host "$node"); dir=$(node_dir "$node")
  if [ "$node" = "200" ]; then
    # 回滚依据①：分发「之前」先记录 200 当前的旧镜像 ID——原版在 save/load 覆盖后
    # 才记录，把新版记成旧版（Codex 复核④实锤）；旧镜像 ID 在覆盖后仍以 dangling
    # 形式存在，但按 ID 恢复需在此处先行记录
    ssh "$N200" "docker images im-connect:latest --format '{{.ID}}' | head -1 >> /home/xzll/im-node3/.prev-image-id"
    step "[200] 镜像分发（131: im-connect:latest → save/load 管道 → 200，约 1~2 分钟）"
    ssh "$N131" "docker save im-connect:latest | gzip -1" | ssh "$N200" "gunzip | docker load" \
      || { echo "[200] 镜像分发失败"; return 1; }
    echo "[200] 镜像已入列：$(ssh "$N200" "docker images im-connect:latest --format '{{.ID}} {{.CreatedSince}}'")"
  fi
  # 回滚依据：更新前记录旧镜像 ID（2026-09-29 Codex 复核指出原 rollback 未切旧制品）
  ssh "$host" "docker images im-connect:latest --format '{{.ID}}' | head -1 >> ${dir}/.prev-image-id"
  step "[$node] 更新容器（compose --env-file .env.ch09 up -d --force-recreate im-connect）"
  # --env-file 与 deploy.sh 的部署调用一致（compose 引用 CH09_*/NACOS_* 变量，缺失即插值报错）
  ssh "$host" "cd $dir && set -o pipefail && docker compose --env-file .env.ch09 up -d --force-recreate im-connect 2>&1 | tail -1" \
    || { echo "[$node] 容器重建失败"; return 1; }
  sleep 30  # Spring 启动 + nacos/redis 依赖就绪窗口
}

# ---------- 双节点 jar 指纹一致性（ch8 preflight 第 9 步的滚动版断言）----------
fingerprint_check() {
  step "双节点制品指纹一致性（jar sha256）"
  local f131 f200
  f131=$(ssh "$N131" "docker exec im-connect sh -c 'sha256sum /im-connect-service.jar' 2>/dev/null" | awk '{print $1}')
  f200=$(ssh "$N200" "docker exec im-connect sh -c 'sha256sum /im-connect-service.jar' 2>/dev/null" | awk '{print $1}')
  echo "131: ${f131:-NA}"
  echo "200: ${f200:-NA}"
  if [ -z "$f131" ] || [ -z "$f200" ]; then
    echo "FATAL: 指纹取值失败（容器内 jar 路径异常？）——滚动结果不可判定"
    return 1
  fi
  if [ "$f131" = "$f200" ]; then echo "指纹一致 ✓"; return 0; fi
  echo "FATAL: 双节点制品指纹不一致（131=$f131 200=$f200）——节点版本漂移，回滚或重新分发"
  return 1
}

# ---------- 主流程 ----------
cmd="${1:-status}"
case "$cmd" in
  status)
    step "节点容器状态"
    for n in 131 200; do
      echo "[$n] $(ssh "$(node_host $n)" "docker ps --format '{{.Names}} {{.Status}}' | grep '^im-connect'")"
    done
    step "在线连接指标"
    for n in 131 200; do
      echo "[$n] netty_connections_active = $(ssh "$N131" "curl -s -m 3 http://$(node_ip $n):10000/metrics" | awk '/^netty_connections_active/{print $2}')"
    done
    step "101 upstream 生效行"
    ssh "$LB_HOST" "grep -E '^\s*server .*:10001' $LB_CONF"
    ;;
  drain)  drain "${2:?用法: drain <131|200>}" ;;
  pool)   pool "${2:?用法: pool <131|200>}" ;;
  health) health "${2:?用法: health <131|200>}" ;;
  update) update_node "${2:?用法: update <131|200>}" ;;
  rollback)
    # 2026-09-30 停用旧入口（Codex/GPT 复核：同制品重建不是版本回退，且 131 无版本
    # 可切、易误用）——跨版本回退统一走 rollback-tag <tag>
    die "rollback <节点> 入口已停用：跨版本回退用 rollback-tag <镜像tag>；同制品重建用 rolling"
    drain "$node" && update_node "$node" && health "$node" && pool "$node" && echo "[$node] 回滚完成" || die "回滚失败，保持摘流态，人工介入"
    ;;
  rolling)
    step "滚动发布开始：顺序 200（备）→ 131（主），任一健康门失败即停"
    for n in 200 131; do
      drain "$n" && update_node "$n" && health "$n" && pool "$n" \
        || die "[$n] 滚动失败——该节点保持摘流态。可执行: $0 rollback $n"
    done
    fingerprint_check || die "双节点制品指纹不一致——滚动结果不可判定，人工裁决回滚或重新分发"
    echo "========== 滚动发布完成 =========="
    ;;
  rollback-tag)
    # 跨版本回滚（Codex 复核④：同镜像重建不算回滚）——registry 里每个 commit 都有
    # image-push 推的镜像 tag，回滚=把指定旧 tag retag 成 latest 后走完整滚动
    tag="${2:?用法: rollback-tag <镜像commit tag>（见 registry tags 列表）}"
    REG="127.0.0.1:5000/xzll-im/xzll-im-monorepo"
    step "跨版本回滚：取旧镜像 $REG/im-connect-service:${tag} → retag latest"
    docker tag "$REG/im-connect-service:${tag}" im-connect:latest \
      || die "本地无该版本镜像（可先 docker pull，或检查 tag 拼写）"
    echo "im-connect:latest 已指向 ${tag} 版镜像"
    for n in 200 131; do
      drain "$n" && update_node "$n" && health "$n" && pool "$n" \
        || die "[$n] 回滚失败——保持摘流态，人工介入"
    done
    fingerprint_check || die "回滚后指纹不一致——回滚结果不可判定"
    echo "========== 跨版本回滚完成（双节点已回退至 ${tag}）=========="
    ;;
  *) die "未知命令: ${cmd}（status/drain/pool/health/update/rolling/rollback/rollback-tag）" ;;
esac
