#!/usr/bin/env bash
# ============================================
# CI 结果通知（批次5c）
# ============================================
# 业界通行的流水线通知是两条腿：
#   ① 邮件：GitLab 内置「Pipeline status emails」集成（Settings→Integrations），
#      前提是 gitlab.rb 配好 SMTP——模板与配置步骤见 docs/ci-pipeline.md；
#      发件凭据（QQ 邮箱授权码）属密钥，走 GitLab 配置不入仓库。
#   ② IM 群机器人：企业微信/钉钉/飞书 webhook，一条 markdown 消息带流水线链接。
# 本脚本管②的作业级自定义通知（如"镜像入仓完成"）；凭据全部来自 masked
# CI variables；未配置则跳过并明说——绝不缺省假装"已通知"。
#
# 用法: ci-notify.sh <标题> <正文（支持企微 markdown 语法）>
# 变量: NOTIFY_WECOM_WEBHOOK（企业微信群机器人地址，masked 变量注入）
# 退出码: 0=已通知或显式跳过；1=配置了 webhook 但发送失败（通知失败必须可见）
# ============================================
set -u

TITLE="${1:?用法: ci-notify.sh <标题> <正文>}"
BODY="${2:-}"
HOOK="${NOTIFY_WECOM_WEBHOOK:-}"

if [ -z "$HOOK" ]; then
  echo "NOTIFY: NOTIFY_WECOM_WEBHOOK 未配置——跳过 IM 通知（占位模式，配置 masked 变量后自动生效）"
  exit 0
fi

# 企微 markdown 消息体（官方协议：msgtype=markdown）
CONTENT="${TITLE}
${BODY}
> 流水线: [#{CI_PIPELINE_ID}](${CI_PIPELINE_URL:-})
> 提交: ${CI_COMMIT_SHORT_SHA:-local} @ ${CI_COMMIT_REF_NAME:-unknown}
> 作业: ${CI_JOB_NAME:-manual} $(date '+%Y-%m-%d %H:%M:%S')"

HTTP_CODE=$(curl -s --max-time 10 --connect-timeout 5 -o /tmp/ci-notify-resp.json -w "%{http_code}" \
  -H "Content-Type: application/json" \
  -d "$(python3 -c "
import json, sys
print(json.dumps({'msgtype': 'markdown', 'markdown': {'content': sys.stdin.read()}}, ensure_ascii=False))
" <<< "$CONTENT")" \
  "$HOOK")
CODE=$?

if [ "$CODE" != "0" ] || [ "$HTTP_CODE" != "200" ]; then
  echo "FATAL: 通知发送失败 http=$HTTP_CODE curl=$CODE $(cat /tmp/ci-notify-resp.json 2>/dev/null | head -c 200)"
  exit 1
fi
echo "NOTIFY: 已发送企业微信通知（http=$HTTP_CODE）"
