#!/bin/bash
# ============================================================================
# 压测统一单轮入口（08 §6；KD-1；round4 收口）
#   ./run-pressure.sh --profile <profile.properties> --preflight
#   ./run-pressure.sh --profile <profile.properties> --run-id <runId>
# preflight 只校验（不登录/不建连/不改环境）；正式运行需已获该 run 的授权。
#
# 退出证据（round4 收口语义）：
#   状态文件固定为 sibling <resultsDir>/<runId>.exit-status——真实 Go main 退出会
#   删除 pressure.pid，正常运行因此写 sibling；这是有效退出记录（不声称正常必定
#   落在运行目录内）。启动时以 noclobber 原子独占认领（并发同 runId 只有一个成功，
#   已有同 runId 运行目录/退出记录一律拒绝且原证据不变）；结束后临时文件+mv 原子
#   改写，普通重定向不覆盖任何旧文件。运行目录仍由 Go 本体独占创建，wrapper 不预占
#   （只拒绝复用）；父 resultsDir 不存在时 mkdir -p 后同样能安全记录配置失败的
#   child 真实退出码。
#
# 停止（TERM/INT）：转发给 child 并继续等待；wait 被信号打断时不收尸、返回 >128，
#   按 trap 中断标志再次 wait 取 child 真实退出码（child 已快速退出时 reap 其留存
#   状态），不用 kill -0 存活探测替代 wait。无孤儿。
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

BIN=./bin/im-stress-test
PROFILE=""
MODE="run"
RUN_ID=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --profile) PROFILE="$2"; shift 2 ;;
        --preflight) MODE="preflight"; shift ;;
        --run-id) RUN_ID="$2"; shift 2 ;;
        *) echo "未知参数: $1（用法: run-pressure.sh --profile <file> [--preflight|--run-id <id>]）"; exit 1 ;;
    esac
done

[ -n "$PROFILE" ] || { echo "缺少 --profile"; exit 1; }
[ -r "$PROFILE" ] || { echo "profile 不可读: $PROFILE"; exit 1; }

# 启动前只读检查：记录生效 nofile 与进程预算（不自动修改系统限制）
NOFILE=$(ulimit -n)
echo "[preflight] 生效 nofile=${NOFILE}（只读记录，不自动调整）"
if [ "$NOFILE" -lt 1024 ] 2>/dev/null; then
    echo "[preflight][WARN] nofile 低于 1024，小流量阶段建议 ≥1024（人工评估后调整，本脚本不改）"
fi

[ -x "$BIN" ] || { echo "缺二进制 $BIN（先 make build / make build-linux）"; exit 1; }

if [ "$MODE" = "preflight" ]; then
    exec "$BIN" -profile "$PROFILE" -preflight
fi

# profile 结果目录（与 Go 同默认 runs；相对路径按本脚本根解析，与真身一致）
RESULTS_DIR="$(awk -F= 'BEGIN{IGNORECASE=0}
    /^[[:space:]]*resultsDir[[:space:]]*=/{gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}' "$PROFILE")"
RESULTS_DIR="${RESULTS_DIR:-runs}"

if [ -z "$RUN_ID" ]; then
    SCENARIO_ID="$(awk -F= 'BEGIN{IGNORECASE=0}
        /^[[:space:]]*scenarioId[[:space:]]*=/{gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}' "$PROFILE")"
    CONNECTIONS="$(awk -F= 'BEGIN{IGNORECASE=0}
        /^[[:space:]]*connections[[:space:]]*=/{gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}' "$PROFILE")"
    SCENARIO_ID="${SCENARIO_ID:-auto}"
    CONNECTIONS="${CONNECTIONS:-0}"
    RUN_ID="$(date +%Y%m%d-%H%M%S)-${SCENARIO_ID}-c${CONNECTIONS}-p$$"
fi

case "$RUN_ID" in
    .|..|*/*) echo "runId 必须是单个目录名: $RUN_ID"; exit 1 ;;
esac

RUN_DIR="$RESULTS_DIR/$RUN_ID"
STATUS_FILE="$RESULTS_DIR/$RUN_ID.exit-status"

# 运行目录由 Go 本体独占创建（mkdir 已存在即失败）；wrapper 只拒绝复用。
if [ -e "$RUN_DIR" ]; then
    echo "运行目录已存在，拒绝覆盖: $RUN_DIR（请换新 runId）"
    exit 1
fi
# 已有同 runId 退出记录：拒绝复用，原证据保持不变。
if [ -e "$STATUS_FILE" ]; then
    echo "同 runId 退出记录已存在，拒绝覆盖（原证据保留）: $STATUS_FILE"
    exit 1
fi

mkdir -p "$RESULTS_DIR"

# 原子独占认领退出证据（noclobber=O_EXCL；并发同 runId 只有一个成功）。
if ! (set -C; printf 'run_id=%s\nstate=claimed\n' "$RUN_ID" > "$STATUS_FILE") 2>/dev/null; then
    echo "同 runId 启动/退出记录被并发占用，拒绝: $STATUS_FILE"
    exit 1
fi

START_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
START_EPOCH="$(date +%s)"

CHILD_PID=""
STOP_SEEN=0
forward_stop() {
    STOP_SEEN=1
    if [ -n "$CHILD_PID" ]; then
        echo "[run-pressure] 收到停止信号，转发 TERM 给 child $CHILD_PID 并等待其有界收尾…"
        kill -TERM "$CHILD_PID" 2>/dev/null || true
    else
        echo "[run-pressure] 收到停止信号但 child 尚未启动，放弃本次运行"
        exit 1
    fi
}
trap forward_stop TERM INT

set +e
"$BIN" -profile "$PROFILE" -run-id "$RUN_ID" &
CHILD_PID=$!
# 认领后改写为 running（自己的认领文件，临时文件+mv 原子改写）。
printf 'run_id=%s\nstate=running\nchild_pid=%s\nstart_utc=%s\nstart_epoch=%s\n' \
    "$RUN_ID" "$CHILD_PID" "$START_UTC" "$START_EPOCH" > "$STATUS_FILE.claiming.$$"
mv -f "$STATUS_FILE.claiming.$$" "$STATUS_FILE"

wait "$CHILD_PID"
CODE=$?
# wait 被 stop 信号打断时不收尸、返回 >128：按 trap 中断标志再次 wait 取 child
# 真实退出码（child 已快速退出则 reap 其留存状态；仍在有界收尾则等它退出）。
while [ "$STOP_SEEN" = "1" ] && [ "$CODE" -gt 128 ]; do
    STOP_SEEN=0
    wait "$CHILD_PID"
    CODE=$?
done
set -e
trap - TERM INT

END_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
END_EPOCH="$(date +%s)"

printf 'run_id=%s\nstate=exited\nchild_pid=%s\nexit_code=%s\nstart_utc=%s\nstart_epoch=%s\nend_utc=%s\nend_epoch=%s\n' \
    "$RUN_ID" "$CHILD_PID" "$CODE" "$START_UTC" "$START_EPOCH" "$END_UTC" "$END_EPOCH" > "$STATUS_FILE.claiming.$$"
mv -f "$STATUS_FILE.claiming.$$" "$STATUS_FILE"

echo "[run-pressure] child=$CHILD_PID 退出码=$CODE 开始=$START_UTC 结束=$END_UTC 状态=$STATUS_FILE"
exit "$CODE"
