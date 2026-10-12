#!/usr/bin/env bash
# CH12-E：真实供应商 live 测试入口。
# 用法：eval/run-live.sh <zhipu|deepseekv4> [pytest 目标，默认 live 测试文件]
#
# 密钥纪律：key 只在本脚本内从作者本地 model-profiles 读取并注入子进程环境，
# 不打印、不落仓库、不写入报告；profile 文件本身在作者工作区（不入库）。
set -euo pipefail

profile="${1:?用法: eval/run-live.sh <zhipu|deepseekv4> [pytest 目标]}"
shift || true
target="${1:-tests/test_live_providers.py}"

bin_dir="/Users/hzz/dosomething/书籍写作/.claude/model-profiles"
profile_file="$bin_dir/${profile}.local.json"
[[ -f "$profile_file" ]] || { echo "profile 不存在: $profile_file" >&2; exit 1; }
command -v jq >/dev/null || { echo "需要 jq" >&2; exit 1; }

KEY="$(jq -r '.env.ANTHROPIC_AUTH_TOKEN' "$profile_file")"
[[ -n "$KEY" && "$KEY" != "null" ]] || { echo "profile 缺 ANTHROPIC_AUTH_TOKEN" >&2; exit 1; }

cd "$(dirname "$0")/.."

case "$profile" in
  zhipu)
    # 智谱 OpenAI 兼容端点（paas/v4）对该 key 报 1113 余额不足；
    # Anthropic 兼容端点（Claude Code 同源通路）有额度 → 走 anthropic 协议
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

echo "[live] profile=$profile base=$AI_CHAT_BASE_URL model=$AI_CHAT_MODEL (key 已注入，不回显)"
exec uv run pytest -q -m live "$target" "${@:2}"
