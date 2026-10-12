#!/bin/bash
# ============================================================
# CH08 压测净场 v3（每轮起压前必跑）—— 2026-09-17 重构
# 依据：docs/performance/stress-test-plan-v3.md §4（净场步骤）+ §1.3（重启巡检）+ pitfalls §十六
#
# 原则（MUST）：真删压测数据，绝不动业务数据；清理后必须核对（落盘 1:1 / MQ diff=0）。
# 覆盖：基础设施巡检 → 停 business → MQ 放水 → Redis 清 → Mongo drop 四集合 → connect 重启
#       → nginx reload → business 启 → JVM 指纹 → token 预热 → 磁盘门槛 → 冒烟 → 汇总
#
# 用法（Mac 本地执行）:
#   bash scripts/preflight-cleanup.sh [--skip-disk] [--smoke <accounts.csv>] [--chatlist <uids.txt>] [runId]
# 例:
#   bash scripts/preflight-cleanup.sh v88-s1-18k
#   bash scripts/preflight-cleanup.sh --smoke ~/ch08-gen/data/accounts-1ka.csv v88-s2
# SEC-28: 凭据外置（CWE-798）——执行前须 export 以下环境变量（fail-fast，缺失即退出）:
#   REDIS_PASSWORD           132 实验栈 redis 密码
#   GRAFANA_ADMIN_PASSWORD   200 Grafana admin 口令（用于起压标注）
# 产物：env-snapshot 落 102:runs/<runId>/env-snapshot.txt（有 runId 时）；退出码 0=全通过
# ============================================================
set -uo pipefail

# SEC-28: 凭据经环境变量读取，仓库不落字面值
REDIS_PASSWORD="${REDIS_PASSWORD:?SEC-28: 需 export REDIS_PASSWORD（132 实验栈 redis 密码）}"
GRAFANA_ADMIN_PASSWORD="${GRAFANA_ADMIN_PASSWORD:?SEC-28: 需 export GRAFANA_ADMIN_PASSWORD（200 Grafana admin 口令）}"

NS="192.168.1.131:9876"
MQ='ssh -o ConnectTimeout=8 xzll@192.168.1.200 docker exec rocketmq-broker /home/rocketmq/rocketmq-all-5.5.1-bin-release/bin/mqadmin'
REDIS="ssh -o ConnectTimeout=8 root@192.168.1.132 docker exec redis redis-cli -a '$REDIS_PASSWORD' --no-auth-warning"
SKIP_DISK=0; SMOKE_CSV=""; CHATLIST=""; RUN_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --skip-disk) SKIP_DISK=1 ;;
    --smoke) SMOKE_CSV="${2:-}"; shift ;;
    --chatlist) CHATLIST="${2:-}"; shift ;;
    --help|-h)
      echo "用法: bash scripts/preflight-cleanup.sh [--skip-disk] [--smoke <accounts.csv>] [--chatlist <uids.txt>] [runId]"
      echo "  runId        轮次标识（写入起压标注与 env-snapshot 归档目录）"
      echo "  --skip-disk  跳过磁盘门槛检查"
      echo "  --smoke      净场后用首个账号做登录冒烟"
      echo "退出码 0=全部通过（才允许起压）；1=有失败项"
      exit 0 ;;
    --*) echo "未知参数: $1（--help 查看用法）"; exit 2 ;;
    *) RUN_ID="$1" ;;
  esac
  shift
done

PASS=0; FAIL=0; SUMMARY=()
step() { echo ""; echo "[$(date '+%H:%M:%S')] === $* ==="; }
ok()   { echo "  ✓ $*"; PASS=$((PASS+1)); SUMMARY+=("✓ $*"); }
bad()  { echo "  ✗ $*"; FAIL=$((FAIL+1)); SUMMARY+=("✗ $*"); }

# ---------- 0) 环境基线快照 ----------
step "0/12 环境基线快照（env-snapshot）"
SNAP=/tmp/env-snapshot-$(date +%Y%m%d-%H%M%S).txt
{
  echo "# CH08 env-snapshot $(date '+%F %T') UTC+8"
  for hp in root@192.168.1.101 root@192.168.1.102 root@192.168.1.130 root@192.168.1.131 root@192.168.1.132 xzll@192.168.1.200; do
    echo "===== $hp ====="
    ssh -o ConnectTimeout=8 -o BatchMode=yes $hp 'uptime; free -h | awk "NR==2"; df -h / /home 2>/dev/null | tail -2; docker ps --format "{{.Names}} {{.Status}}" 2>/dev/null' 2>/dev/null
  done
  echo "===== 101 ens192 ====="; ssh -o ConnectTimeout=8 root@192.168.1.101 'ip -4 addr show ens192 | grep inet' 2>/dev/null
} | tee "$SNAP"
if [ -n "$RUN_ID" ]; then
  # ⚠️ 发压器硬校验「runs/<runId>/ 必须尚不存在」（防覆盖旧轮证据），故快照**不能**写进 runs/<runId>/——
  #    否则 102 侧 genb 直接拒绝启动（2026-09-17 双发首轮踩到）。改存独立的 env-snapshots/。
  ssh -o ConnectTimeout=8 root@192.168.1.102 "mkdir -p /home/xzll/ch08-c1-10000/env-snapshots" 2>/dev/null
  scp -q -o ConnectTimeout=8 "$SNAP" root@192.168.1.102:/home/xzll/ch08-c1-10000/env-snapshots/$RUN_ID.txt \
    && ok "快照归档 102:env-snapshots/$RUN_ID.txt" || bad "快照归档失败"
fi

# ---------- 1) 基础设施巡检（v3 新增：mongod/redis/三源IP/冗余实例） ----------
step "1/12 基础设施巡检"
ssh -o ConnectTimeout=8 root@192.168.1.130 "systemctl is-active mongod" 2>/dev/null | grep -qx active \
  && ok "mongod@130 active" || bad "mongod@130 未运行（查 /etc/mongod.conf 是否含 6.0 不支持的参数）"
$REDIS PING 2>/dev/null | grep -qx PONG && ok "Redis@132 PONG" || bad "Redis@132 不可用"
IPCNT=$(ssh -o ConnectTimeout=8 root@192.168.1.101 "ip -4 addr show ens192 | grep -c 'inet '" 2>/dev/null)
[ "${IPCNT:-0}" -ge 3 ] && ok "101 三源 IP 齐（${IPCNT} 个）" || bad "101 源 IP 不足（${IPCNT:-0} 个，须含 .101/.196/.197）→ nginx 2/3 上游 bind 失败"
# 102 侧三源 IP（c1 十万连接档按 sourceIps=.102/.198/.199 绑定；缺别名则 2/3 拨号失败，2026-09-17 实测）
IPCNT102=$(ssh -o ConnectTimeout=8 root@192.168.1.102 "ip -4 addr show ens192 | grep -c 'inet '" 2>/dev/null)
[ "${IPCNT102:-0}" -ge 3 ] && ok "102 三源 IP 齐（${IPCNT102} 个）" || bad "102 源 IP 不足（${IPCNT102:-0} 个，须含 .102/.198/.199）→ c1 档 2/3 拨号失败（stress_connections_failed{dial} ≈ 2×成功数）"
GHOST=$(ssh -o ConnectTimeout=8 root@192.168.1.131 'docker ps --format "{{.Names}}" | grep -x im-business' 2>/dev/null)
[ -z "$GHOST" ] && ok "131 无幽灵 business" || bad "131 幽灵 business 在跑（必须停，否则消费组 #Count=2）"
REDUND=$(ssh -o ConnectTimeout=8 root@192.168.1.132 'docker ps --format "{{.Names}}" | grep -xE "im-connect-2|baby-record-.*"' 2>/dev/null)
[ -z "$REDUND" ] && ok "132 无冗余实例（connect-2 / baby-record 已停）" || bad "132 冗余实例在跑: ${REDUND}"
# 内存门槛（v3：connect 12g+4g direct AlwaysPreTouch / business 12g，宿主必须留量，防内核 OOM 复发）
for hp in root@192.168.1.131 root@192.168.1.132; do
  AVAIL=$(ssh -o ConnectTimeout=8 $hp "free -g | awk 'NR==2{print \$7}'" 2>/dev/null)
  [ "${AVAIL:-0}" -ge 14 ] && ok "$hp 可用内存 ${AVAIL}G（门槛 14G）" || bad "$hp 可用内存仅 ${AVAIL}G（门槛 14G）——12G 堆服务有 OOM 风险，先停旁路服务"
done

# ---------- 2) 停 business（消费组离线，reset 才彻底） ----------
step "2/12 停 business@132"
ssh -o ConnectTimeout=8 root@192.168.1.132 "cd /home/hzz/im/xzll-im && docker compose stop im-business" >/dev/null 2>&1 \
  && ok "business 已停" || bad "business 停止失败"

# ---------- 3) MQ 放水 ----------
step "3/12 MQ 位点重置（offline reset to now）"
$MQ resetOffsetByTime -n $NS -g C2C_MSG_CONSUMER_GROUP -t XZLL-C2CMSG-TOPIC -s now >/dev/null 2>&1
$MQ resetOffsetByTime -n $NS -g C2C_MSG_CONSUMER_GROUP -t '%RETRY%C2C_MSG_CONSUMER_GROUP' -s now >/dev/null 2>&1
$MQ resetOffsetByTime -n $NS -g SERVER_ACK_RETRY_CONSUMER_GROUP -t SERVER_ACK_RETRY_TOPIC -s now >/dev/null 2>&1
$MQ resetOffsetByTime -n $NS -g SERVER_ACK_RETRY_CONSUMER_GROUP -t '%RETRY%SERVER_ACK_RETRY_CONSUMER_GROUP' -s now >/dev/null 2>&1
$MQ resetOffsetByTime -n $NS -g GROUP_MSG_EVENT_CONSUMER_GROUP -t XZLL-GROUPMSG-TOPIC -s now >/dev/null 2>&1
$MQ resetOffsetByTime -n $NS -g GROUP_MSG_EVENT_CONSUMER_GROUP -t '%RETRY%GROUP_MSG_EVENT_CONSUMER_GROUP' -s now >/dev/null 2>&1
ok "已重置 C2C / GROUP / ACK_RETRY 及 %RETRY%"

# ---------- 4) Redis 清（只删压测键；禁 FLUSHDB） ----------
step "4/12 Redis 清理压测键"
$REDIS DEL C2C_MSG_RETRY_QUEUE C2C_MSG_RETRY_INDEX >/dev/null 2>&1
n=0; for k in $($REDIS --scan --pattern 'C2C_MSG_RETRY_DELIVERED:*' 2>/dev/null | head -20000); do $REDIS DEL "$k" >/dev/null 2>&1; n=$((n+1)); done
ok "重试队列/墓碑已清（delivered=${n}，dbsize=$($REDIS DBSIZE 2>/dev/null)）"
if [ -n "$CHATLIST" ] && [ -f "$CHATLIST" ]; then
  c=0
  while read -r uid; do [ -z "$uid" ] && continue; $REDIS DEL "chat:list:$uid" >/dev/null 2>&1; c=$((c+1)); done < "$CHATLIST"
  ok "chat:list 已清 ${c} 个账号"
fi

# ---------- 5) Mongo 清（drop 四集合 + 重建索引；业务库不碰） ----------
step "5/12 Mongo 清理（drop 压测集合 + 重建索引）"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "${REPO_DIR}/scripts/mongo-clean-v3.sh" ] && \
  scp -q -o ConnectTimeout=8 "${REPO_DIR}/scripts/mongo-clean-v3.sh" root@192.168.1.130:/root/mongo-clean-v3.sh
MOUT=$(ssh -o ConnectTimeout=10 root@192.168.1.130 'sh /root/mongo-clean-v3.sh' 2>&1)
echo "$MOUT" | grep -E 'dropped|absent|indexes|count' | sed 's/^/  /'
echo "$MOUT" | grep -q 'indexes c2c=' && ok "Mongo 净场完成（四集合 drop + 索引重建）" || bad "Mongo 净场失败"

# ---------- 6) connect 重启 + nginx reload ----------
step "6/12 connect 重启@131 + nginx reload@101"
ssh -o ConnectTimeout=8 root@192.168.1.131 "docker restart im-connect" >/dev/null 2>&1 && ok "im-connect 已重启" || bad "im-connect 重启失败"
ssh -o ConnectTimeout=8 root@192.168.1.101 "/home/hzz/nginx/sbin/nginx -s reload" >/dev/null 2>&1 && ok "nginx 已 reload" || bad "nginx reload 失败"

# ---------- 7) business 启 + 等消费组重挂 ----------
step "7/12 启动 business@132 并等待重挂（45s）"
ssh -o ConnectTimeout=8 root@192.168.1.132 "cd /home/hzz/im/xzll-im && docker compose start im-business" >/dev/null 2>&1 \
  && ok "business 已启动" || bad "business 启动失败"
sleep 45

# ---------- 8) 消费组核对（#Count=1 + diff=0） ----------
step "8/12 消费组核对（#Count 与 diff）"
PROG=$($MQ consumerProgress -n $NS 2>/dev/null)
echo "$PROG" | grep -E 'C2C_MSG_CONSUMER_GROUP|GROUP_MSG_EVENT_CONSUMER_GROUP|SERVER_ACK_RETRY_CONSUMER_GROUP' | sed 's/^/  /'
CNT2=$(echo "$PROG" | awk '/C2C_MSG_CONSUMER_GROUP|GROUP_MSG_EVENT_CONSUMER_GROUP/{print $2}' | grep -cv '^1$')
DIFFNZ=$(echo "$PROG" | awk 'NR>1 && $NF+0 != 0 {c++} END{print c+0}')
[ "$CNT2" -eq 0 ] && ok "核心消费组 #Count=1" || bad "有消费组实例数≠1（幽灵实例？）"
[ "$DIFFNZ" -eq 0 ] && ok "全组 diff=0" || bad "存在非零 diff 的消费组（${DIFFNZ} 个）"

# ---------- 9) JVM 指纹（v3 冻结基线） ----------
step "9/12 JVM 指纹核对（基线见 docker-compose.yml 头部注释）"
FP131=$(ssh -o ConnectTimeout=8 root@192.168.1.131 'for c in im-connect im-gateway im-auth; do docker ps --format "{{.Names}}" | grep -qx $c && echo "$c:$(docker inspect $c --format "{{range .Config.Env}}{{println .}}{{end}}" | grep "^JAVA_OPTS" | grep -oE "\-Xms[0-9a-z]+|\-Xmx[0-9a-z]+|MaxDirectMemorySize=[0-9a-z]+" | tr "\n" " ")"; done' 2>/dev/null)
FP132=$(ssh -o ConnectTimeout=8 root@192.168.1.132 'for c in im-business; do docker ps --format "{{.Names}}" | grep -qx $c && echo "$c:$(docker inspect $c --format "{{range .Config.Env}}{{println .}}{{end}}" | grep "^JAVA_OPTS" | grep -oE "\-Xms[0-9a-z]+|\-Xmx[0-9a-z]+|UseG1GC" | tr "\n" " ")"; done' 2>/dev/null)
echo "  131: $FP131"; echo "  132: $FP132"
{ echo "$FP131" | grep -q 'connect:-Xms12g -Xmx12g' && echo "$FP131" | grep -q 'MaxDirectMemorySize=4g'; } \
  && ok "connect 指纹符合基线（12g/12g+4g）" || bad "connect 指纹不符（upload 覆盖 or 未重建？）"
echo "$FP132" | grep -q 'business:-Xms12g -Xmx12g' && ok "business 指纹符合基线（12g/12g G1）" || bad "business 指纹不符"
# 容器内存上限校验（v3 事故：堆 12g + direct 4g 撞 12G limit → JVM 启动即 Failed to commit memory）
LIM=$(ssh -o ConnectTimeout=8 root@192.168.1.131 "docker inspect im-connect --format '{{.HostConfig.Memory}}'" 2>/dev/null)
NEED=$((17 * 1024 * 1024 * 1024))
if [ "${LIM:-0}" -ge "$NEED" ]; then ok "connect 容器内存上限 $((${LIM}/1073741824))G ≥ 17G（堆12g+direct4g+余量）"; else bad "connect 容器上限过低（$((${LIM:-0}/1073741824))G < 17G）——JVM 会起不来"; fi

# ---------- 10) token 预热 + 磁盘门槛 ----------
step "10/12 token 预热与磁盘门槛"
IDX=$($REDIS --scan --pattern 'userLogin:token:index:*' 2>/dev/null | wc -l | tr -d ' ')
echo "  userLogin:token:index:* = ${IDX}"
[ "${IDX:-0}" -ge 10000 ] && ok "token 索引已预热（${IDX}）" || bad "token 索引不足（${IDX}）→ 大规模登录会退化为 SCAN 风暴"
if [ $SKIP_DISK -eq 0 ]; then
  chk(){ a=$(ssh -o ConnectTimeout=8 $1 "df -h $2 2>/dev/null | tail -1 | awk '{print \$4}'" 2>/dev/null); echo "  $1 $2 可用 ${a:-N/A}（门槛 $3）"; }
  chk root@192.168.1.131 / 10G; chk root@192.168.1.131 /home 30G
  chk root@192.168.1.132 / 10G; chk root@192.168.1.132 /home 30G
  chk root@192.168.1.102 / 10G; chk root@192.168.1.102 /home 30G
  chk xzll@192.168.1.200 / 40G; chk root@192.168.1.101 / 8G
  ok "磁盘门槛已检查（明细见上）"
fi

# ---------- 11) 冒烟（可选） ----------
step "11/12 冒烟"
if [ -n "$SMOKE_CSV" ] && [ -f "$SMOKE_CSV" ]; then
  U=$(grep -v '^username' "$SMOKE_CSV" | head -1 | cut -d, -f1)
  P=$(grep -v '^username' "$SMOKE_CSV" | head -1 | cut -d, -f2)
  T0=$(python3 -c 'import time;print(int(time.time()*1000))')   # macOS date 不支持 %N（NaN 毫秒会静默跳过本步）
  RESP=$(curl -s -m 10 -X POST http://192.168.1.101:8090/im-auth/oauth/token -d "username=$U" -d "password=$P" -d "device_type=1" 2>/dev/null)
  T1=$(python3 -c 'import time;print(int(time.time()*1000))'); MS=$(( T1-T0 ))
  echo "$RESP" | grep -q '"token"' && ok "登录冒烟通过（${MS}ms）" || bad "登录冒烟失败（${MS}ms）：$(echo "$RESP" | head -c 160)"
else
  echo "  (跳过：未提供 --smoke <accounts.csv>)"
fi

# ---------- 11.5) Grafana 起压标注（事后看板多轮隔离用） ----------
step "11.5 Grafana 起压标注"
GRAFANA="http://192.168.1.200:3000"
# SEC-28: 口令经环境变量 GRAFANA_ADMIN_PASSWORD 提供（头部 fail-fast 已校验）
GAUTH="admin:${GRAFANA_ADMIN_PASSWORD}"
NOW_MS=$(($(date +%s%3N)))
curl -s -m 8 -u "$GAUTH" -H "Content-Type: application/json" -X POST "$GRAFANA/api/annotations" \
  -d "{\"time\":$NOW_MS,\"tags\":[\"ch08\",\"stress-start\"],\"text\":\"🚀 起压: ${RUN_ID:-未命名轮}（净场通过）\"}" >/dev/null 2>&1 \
  && ok "起压标注已写（runId=${RUN_ID:-未命名轮}）" || bad "标注写入失败（不影响起压）"

# ---------- 12) 汇总 ----------
step "12/12 净场汇总"
for s in "${SUMMARY[@]}"; do echo "  $s"; done
echo ""
if [ $FAIL -eq 0 ]; then
  echo "  ✅ preflight v3 全部通过（$PASS 项）——可以起压"
  exit 0
else
  echo "  ❌ preflight v3 有 $FAIL 项失败（通过 $PASS 项）——先修再压"
  exit 1
fi
