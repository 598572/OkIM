#!/bin/bash
# ============================================================================
# 按 runId 定向停止（08 §7：禁止不分轮次的全局 pkill）
#   ./stop-pressure.sh --run-id <runId> [--results-dir runs]
# 进程身份校验（R3：准确停止，显式与自动生成 runId 均可、拒绝误停）：
#   1) 运行目录存在且 PID 文件记录的 runId 与请求完全相等（精确等值，
#      非子串/正则——run-1 不会误配 run-10，正则符号原样当字面量）；
#   2) 实际可执行文件为 im-stress-test，路径与记录相等（不信任 argv0）；
#   3) 进程启动时间（ps lstart）与记录一致（PID 复用后启动时间必变）。
# PID 文件四行：PID / runId / lstart / 可执行文件绝对路径（不含凭据）。
# macOS 需要 lsof；Linux 使用 /proc/<PID>/exe。身份读取失败即拒绝发信号。
# ============================================================================
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/.."

RUN_ID=""
RESULTS_DIR="runs"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --run-id) RUN_ID="$2"; shift 2 ;;
        --results-dir) RESULTS_DIR="$2"; shift 2 ;;
        *) echo "未知参数: $1"; exit 1 ;;
    esac
done
[ -n "$RUN_ID" ] || { echo "缺少 --run-id"; exit 1; }
case "$RUN_ID" in
    .|..|*/*|*$'\n'*|*$'\r'*) echo "runId 必须是单个目录名"; exit 1 ;;
esac

RUN_DIR="$RESULTS_DIR/$RUN_ID"
[ -d "$RUN_DIR" ] || { echo "runId 不存在: $RUN_ID（拒绝停止；核对 --run-id 与 --results-dir）"; exit 1; }
PID_FILE="$RUN_DIR/pressure.pid"
[ -r "$PID_FILE" ] || { echo "PID 文件不存在: $PID_FILE（身份不可验证）"; exit 1; }

PID=$(sed -n '1p' "$PID_FILE")
RECORDED_RUNID=$(sed -n '2p' "$PID_FILE")
RECORDED_START=$(sed -n '3p' "$PID_FILE" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
RECORDED_EXE=$(sed -n '4p' "$PID_FILE")
[[ "$PID" =~ ^[1-9][0-9]*$ ]] && [ "$PID" -gt 1 ] || { echo "PID 文件损坏（PID 非数字）: $PID_FILE"; exit 1; }
if [ -z "$RECORDED_RUNID" ] || [ -z "$RECORDED_START" ] || [ -z "$RECORDED_EXE" ]; then
    echo "PID 文件格式过旧（缺 runId/启动时间/可执行文件记录），拒绝停止: $PID_FILE"; exit 1
fi
[ "$RECORDED_RUNID" = "$RUN_ID" ] || { echo "PID 文件 runId 记录不符，拒绝：记录=$RECORDED_RUNID 请求=$RUN_ID"; exit 1; }

if ! kill -0 "$PID" 2>/dev/null; then
    echo "进程 $PID 已退出（身份过期），拒绝停止：$RUN_ID"
    exit 1
fi

# comm 在 macOS 上可能是完整路径，也可能被 exec -a 改名；读取内核的文件映射。
case "$(uname -s)" in
    Darwin)
        command -v lsof >/dev/null 2>&1 || { echo "缺少 lsof，无法验证实际可执行文件，拒绝停止"; exit 1; }
        LIVE_EXE=$(lsof -a -p "$PID" -d txt -Fn 2>/dev/null | awk '/^n/ && !seen++ {print substr($0, 2)}') || {
            echo "无法读取实际可执行文件，拒绝停止"; exit 1;
        }
        ;;
    Linux)
        LIVE_EXE=$(readlink "/proc/$PID/exe") || { echo "无法读取实际可执行文件，拒绝停止"; exit 1; }
        ;;
    *) echo "进程身份验证仅支持 macOS/Linux，拒绝停止"; exit 1 ;;
esac
[ -n "$LIVE_EXE" ] || { echo "实际可执行文件为空，拒绝停止"; exit 1; }
[ "${LIVE_EXE##*/}" = "im-stress-test" ] || {
    echo "PID $PID 可执行文件不是 im-stress-test（疑似 PID 复用），拒绝停止"
    exit 1
}
# macOS 的 /var 与 /private/var 等目录别名统一成物理路径。
LIVE_EXE=$(cd "$(dirname "$LIVE_EXE")" && printf '%s/%s\n' "$(pwd -P)" "${LIVE_EXE##*/}") || {
    echo "无法解析可执行文件路径，拒绝停止"; exit 1;
}
[ "$LIVE_EXE" = "$RECORDED_EXE" ] || { echo "实际可执行文件与记录不符（PID 复用），拒绝停止"; exit 1; }

LIVE_START=$(ps -p "$PID" -o lstart= | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
[ -n "$LIVE_START" ] || { echo "无法读取进程启动身份（ps lstart），拒绝停止"; exit 1; }
[ "$LIVE_START" = "$RECORDED_START" ] || { echo "进程启动时间与记录不符（PID 复用），拒绝停止：记录=$RECORDED_START 实际=$LIVE_START"; exit 1; }

kill -TERM "$PID"
echo "已向 $PID（$RUN_ID）发送 SIGTERM，等待有界收尾…"
for _ in $(seq 1 100); do
    kill -0 "$PID" 2>/dev/null || { echo "进程已退出；summary 见 $RUN_DIR/summary.json"; exit 0; }
    sleep 0.2
done
echo "20s 未退出，仍存活：$PID（人工介入）"
exit 1
