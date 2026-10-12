#!/usr/bin/env bash
# CH12-E：真实模型评测入口（离线语料 + 真实模型 = 可人工判定的真实输出）。
# 用法：eval/run-eval-live.sh <zhipu|deepseekv4> [runner 参数...]
# 例：  eval/run-eval-live.sh zhipu --split development --limit 5 --output eval/results/dev-live-zhipu.jsonl
set -euo pipefail

profile="${1:?用法: eval/run-eval-live.sh <zhipu|deepseekv4> [runner 参数...]}"
shift || true
target_args="${*:-"--split development --limit 5"}"

bin_dir="/Users/hzz/dosomething/书籍写作/.claude/model-profiles"
profile_file="$bin_dir/${profile}.local.json"
[[ -f "$profile_file" ]] || { echo "profile 不存在: $profile_file" >&2; exit 1; }
command -v jq >/dev/null || { echo "需要 jq" >&2; exit 1; }

KEY="$(jq -r '.env.ANTHROPIC_AUTH_TOKEN' "$profile_file")"
[[ -n "$KEY" && "$KEY" != "null" ]] || { echo "profile 缺 ANTHROPIC_AUTH_TOKEN" >&2; exit 1; }

cd "$(dirname "$0")/.."

case "$profile" in
  zhipu)
    export AI_CHAT_PROVIDER="anthropic_compat"
    export AI_CHAT_BASE_URL="https://open.bigmodel.cn/api/anthropic"
    export AI_CHAT_MODEL="${AI_CHAT_MODEL:-glm-5.3-flash}"
    ;;
  deepseekv4)
    export AI_CHAT_PROVIDER="openai_compat"
    export AI_CHAT_BASE_URL="https://api.deepseek.com"
    export AI_CHAT_MODEL="${AI_CHAT_MODEL:-deepseek-flash}"
    ;;
  *) echo "未知 profile: $profile" >&2; exit 1 ;;
esac
export AI_CHAT_API_KEY="$KEY"

echo "[live-eval] profile=$profile base=$AI_CHAT_BASE_URL model=$AI_CHAT_MODEL (key 已注入，不回显)"
exec uv run python eval/eval_runner.py $target_args
