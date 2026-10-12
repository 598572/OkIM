#!/usr/bin/env bash
# ============================================
# OpenSpec 校验脚本（本地 Hook 与 GitLab CI 共用同一份）
# ============================================
# 用法:
#   check-openspec.sh --all          校验全部规格与 change（CI validate 作业、Hook 默认）
#   check-openspec.sh <change-id>    校验单个 change（开发/修复时定点快速反馈）
#
# 退出码: openspec 原生退出码（0=通过，非 0=失败）
# 环境: CI(shell executor) 与本地均可；openspec CLI 缺失时按钉定版本自动安装（npmmirror）
# ============================================
set -euo pipefail

target="${1:---all}"

# openspec 目录在聚合仓根
repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"

if ! command -v openspec >/dev/null 2>&1; then
  echo "[check-openspec] openspec CLI 不在 PATH，按钉定版本安装（用户前缀，免 root）..." >&2
  npm config set prefix "$HOME/.npm-local"
  export PATH="$HOME/.npm-local/bin:$PATH"
  npm install -g @fission-ai/openspec@1.8.0 --registry=https://registry.npmmirror.com >&2
fi

if [ "$target" = "--all" ]; then
  exec openspec validate --all
else
  exec openspec validate "$target" --type change
fi
