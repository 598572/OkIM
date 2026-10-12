#!/bin/bash
# ============================================================================
# IM 压测快捷脚本（契约版）
# ============================================================================
# 2026-09-04 起：真实登录契约版——所有场景需要 -accounts-csv（仓库外账号文件）。
# 旧预设（conn1k/conn10k 等过万连接、直连 131+132 双机）已作废：
#   - 连接数硬上限 100（冒烟阶段）；132 直连不在白名单，双节点必须走 101:8090。
# 新用法见模块 README.md「快速开始（契约版）」。
#
# 冒烟快捷方式（本脚本保留最小集）：
#   ./stress-test.sh smoke1 <accounts.csv>   # 1 用户直连 131，2 分钟（登录/建连/心跳链路）
#   ./stress-test.sh smoke10 <accounts.csv>  # 10 用户直连 131，固定配对 5s 一条，3 分钟
#   ./stress-test.sh smoke100 <accounts.csv> # 100 用户双节点经 101 Nginx，5 分钟
#   ./stress-test.sh smoke100-131 <accounts.csv> # 100 用户单机直连 131，5 分钟
# ============================================================================

set -e
cd "$(dirname "$0")/.."
BIN=./bin/im-stress-test
CSV=${2:?用法: stress-test.sh <smoke1|smoke10|smoke100|smoke100-131> <accounts.csv 绝对路径>}

[ -x "$BIN" ] || { echo "缺二进制 $BIN（先 make build / make build-linux）"; exit 1; }
[ -r "$CSV" ] || { echo "账号文件不可读: $CSV"; exit 1; }

case "$1" in
    smoke1)      exec "$BIN" -scenario=c2c -targets=192.168.1.131:10001 -connections=1   -ramp-up=1 -msg-interval=5s -duration=2m -accounts-csv="$CSV" ;;
    smoke10)     exec "$BIN" -scenario=c2c -targets=192.168.1.131:10001 -connections=10  -ramp-up=1 -msg-interval=5s -duration=3m -accounts-csv="$CSV" ;;
    smoke100)    exec "$BIN" -scenario=c2c -targets=192.168.1.101:8090  -connections=100 -ramp-up=3 -msg-interval=5s -duration=5m -accounts-csv="$CSV" ;;
    smoke100-131) exec "$BIN" -scenario=c2c -targets=192.168.1.131:10001 -connections=100 -ramp-up=3 -msg-interval=5s -duration=5m -accounts-csv="$CSV" ;;
    *) echo "用法: stress-test.sh <smoke1|smoke10|smoke100|smoke100-131> <accounts.csv>"; exit 1 ;;
esac
