#!/usr/bin/env bash
# ============================================
# 第十章 · 安全闸机 GATE（CI 现算版）
# ============================================
# 第九章 GATE 是人工检查+24h 时效；本脚本是它在流水线里的对应物——
# 每次安全扫描作业开工前现算五项，任何一项不过即拒绝扫描（fail-closed）。
# 业界锚点：Grype 对漏洞库超 5 天直接拒扫（issue#870）；本仓库默认放宽到
# 30 天（离线播种环境，人工定期换库），可用 GATE_MAX_DB_AGE_DAYS 覆盖。
#
# 检查项：
#   1. 授权开关    CH09_SCAN_AUTHORIZED=1（第九章口径：扫描须显式授权）
#   2. 工具指纹    trivy/gitleaks 版本 = 钉定版本（防环境漂移导致静默变行为）
#   3. 基线资产    .gitleaksignore×2 / .trivyignore 存在（缺基线=全量报警回归）
#   4. 语义基线    semgrep 基线提交在检出仓库中可达（防浅克隆丢基线，假"新增"）
#   5. 数据新鲜度  主漏洞库+java-db 的 UpdatedAt 距今 <= GATE_MAX_DB_AGE_DAYS
#
# 用法: check-security-gate.sh <报告输出目录>
# 退出码: 0=GO；1=NO-GO（原因逐行打印）
# ============================================
set -u

REPORT_DIR="${1:?用法: check-security-gate.sh <报告输出目录>}"
PINNED_TRIVY="${PINNED_TRIVY:-0.74.0}"
PINNED_GITLEAKS="${PINNED_GITLEAKS:-8.30.1}"
MAX_DB_AGE_DAYS="${GATE_MAX_DB_AGE_DAYS:-30}"
TRIVY_BIN="${TRIVY_BIN:-$HOME/.ch10-sec/bin/trivy}"
GITLEAKS_BIN="${GITLEAKS_BIN:-$HOME/.ch10-sec/bin/gitleaks}"
SEMGRP_BASELINE="${SEMGREP_BASELINE:-28b57742}"
TRIVY_CACHE="${TRIVY_CACHE:-$HOME/.cache/trivy}"
NOW_EPOCH=$(date +%s)

verdicts=()
fail=0
check() { # check <项> <结果GO|NO-GO> <说明>
  verdicts+=("$1"$'\t'"$2"$'\t'"$3")
  [ "$2" = "NO-GO" ] && fail=1
}

# 1. 授权开关（兼容 yes/1 两种写法）
if [ "${CH09_SCAN_AUTHORIZED:-}" = "yes" ] || [ "${CH09_SCAN_AUTHORIZED:-}" = "1" ]; then
  check "授权开关" "GO" "CH09_SCAN_AUTHORIZED 已显式开启"
else
  check "授权开关" "NO-GO" "CH09_SCAN_AUTHORIZED 未显式开启（第九章口径：扫描须授权）"
fi

# 2. 工具指纹（-c /dev/null 防御 CWD 杂物 trivy.yaml：trivy 会自动加载，
#    配置不可读时直接 FATAL——2026-09-28 实测的"环境漂移"案例）
V_TRIVY=$("$TRIVY_BIN" --version -c /dev/null 2>/dev/null | head -1 | awk '{print $2}')
V_GITLEAKS=$("$GITLEAKS_BIN" version 2>/dev/null | tail -1 | awk '{print $1}')
# 注意：此处不用 `[ A = B ] && x || y` 结构——check() 在 GO 分支返回非零时
# 会连带触发 || 分支（2026-09-28 实测一次输出同时打出 GO 和 NO-GO 两行）
if [ "$V_TRIVY" = "$PINNED_TRIVY" ]; then check "trivy 指纹" "GO" "$V_TRIVY"
else check "trivy 指纹" "NO-GO" "实测 $V_TRIVY ≠ 钉定 $PINNED_TRIVY"; fi
if [ "$V_GITLEAKS" = "$PINNED_GITLEAKS" ]; then check "gitleaks 指纹" "GO" "$V_GITLEAKS"
else check "gitleaks 指纹" "NO-GO" "实测 $V_GITLEAKS ≠ 钉定 $PINNED_GITLEAKS"; fi

# 3. 基线资产（仓库根 + 服务端子目录）
asset() { # asset <路径> <名称>
  if [ -s "$1" ]; then check "$2" "GO" "$(grep -c '^[^#]' "$1" | tr -d ' ') 条"; else check "$2" "NO-GO" "缺失或为空：$1"; fi
}
asset ".gitleaksignore" "基线·gitleaks(根)"
asset "xzll-im-server/.gitleaksignore" "基线·gitleaks(服务端)"
asset ".trivyignore" "基线·trivy"

# 4. 语义基线可达
if git -C . cat-file -e "${SEMGRP_BASELINE}^{commit}" 2>/dev/null; then
  check "semgrep 语义基线" "GO" "$SEMGRP_BASELINE 可达"
else
  check "semgrep 语义基线" "NO-GO" "提交 $SEMGRP_BASELINE 不可达（浅克隆？）——基线失效会把存量误报成新增"
fi

# 5. 数据新鲜度（Grype 锚点：库太旧=扫描证据失效）
db_age() { # db_age <metadata.json> <名称>
  local f="$1" label="$2" age
  if [ ! -f "$f" ]; then check "$label" "NO-GO" "metadata 缺失：$f"; return; fi
  # 用 python 解析时间：GNU date 的 -d 语法不可移植（mac 实测得 2 万天假龄）；
  # 且须兼容 CentOS7 的 python3.6（无 fromisoformat，3.7 才有——本机新版能跑、
  # CI 报 ERR 的环境漂移实录），trivy 时间戳带 9 位纳秒，截断到秒即可（天粒度）
  age=$(python3 - "$f" <<'PYEOF'
import json, sys, re
from datetime import datetime
try:
    upd = json.load(open(sys.argv[1]))["UpdatedAt"]
    m = re.match(r"(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})", upd)
    dt = datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S")
    print(max(0, (datetime.utcnow() - dt).days))
except Exception:
    print("ERR")
PYEOF
) 2>/dev/null
  if [ -z "$age" ] || [ "$age" = "ERR" ]; then check "$label" "NO-GO" "UpdatedAt 解析失败：$f"; return; fi
  if [ "$age" -le "$MAX_DB_AGE_DAYS" ]; then
    check "$label" "GO" "${age} 天前更新（上限 ${MAX_DB_AGE_DAYS} 天）"
  else
    check "$label" "NO-GO" "${age} 天前更新 > 上限 ${MAX_DB_AGE_DAYS} 天——漏洞库过期，扫描证据失效，需重新播种"
  fi
}
db_age "$TRIVY_CACHE/db/metadata.json" "漏洞库·主库"
db_age "$TRIVY_CACHE/java-db/metadata.json" "漏洞库·java-db"

# 输出与裁决
mkdir -p "$REPORT_DIR"
{
  printf "检查项\t裁决\t说明\n"
  printf "%s\n" "${verdicts[@]}"
} | tee "$REPORT_DIR/security-gate.tsv"

echo "== GATE 裁决 =="
if [ "$fail" = "1" ]; then echo "NO-GO：存在未通过项，拒绝执行安全扫描（fail-closed）"; exit 1; fi
echo "GO：${#verdicts[@]} 项全过，闸机放行"
