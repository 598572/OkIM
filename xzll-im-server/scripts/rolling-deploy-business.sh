#!/usr/bin/env bash
# ============================================
# round-7：im-business 拉取式部署脚本（132；正规 registry 推拉链）
# ============================================
# 流程：132 用 CI_JOB_TOKEN 登录 GitLab Registry(131:5050) → 拉取本提交镜像
#      → retag im-business:latest → compose up -d im-business → 健康探针。
# 5050(nginx) 与 CI 推送侧 127.0.0.1:5000 为同一 registry 存储；
# 132 daemon insecure 白名单已含 192.168.1.131:5050。
# 用法（CI 作业内）：REG=... TAG=... TOKEN=... bash scripts/rolling-deploy-business.sh
# ============================================
set -euo pipefail
REG="${1:?用法: $0 <registry> <tag> <job_token> [project_path]}"
TAG="${2:?用法: $0 <registry> <tag> <job_token> [project_path]}"
TOKEN="${3:?用法: $0 <registry> <tag> <job_token> [project_path]}"
# registry 仓库路径含项目全名（xzll-im/xzll-im-monorepo/im-business-service），
# 与 CI 推送侧 127.0.0.1:5000/$CI_PROJECT_PATH/<service> 同一存储
PROJECT_PATH="${4:-xzll-im/xzll-im-monorepo}"
N132="root@192.168.1.132"

step() { echo "---- $* ----"; }

step "132 登录 registry 并拉取本提交镜像 ($PROJECT_PATH/im-business-service:$TAG)"
ssh "$N132" "echo -n '$TOKEN' | docker login '$REG' --username gitlab-ci-token --password-stdin"
ssh "$N132" "docker pull '$REG/$PROJECT_PATH/im-business-service:$TAG'"

step "132 retag 为 im-business:latest 并重建容器"
# --env-file .env.ch09 必带（与 deploy.sh 同款）：默认 .env 的 NACOS_PASSWORD 与
# 测试 Nacos 不匹配 → 配置中心拉取失败 → DataSource 无 url 启动即崩
# （2026-10-08 流水线 291 后 132 双对照实验实证：不带崩/带起 401）
ssh "$N132" "docker tag '$REG/$PROJECT_PATH/im-business-service:$TAG' im-business:latest && cd /home/hzz/im/xzll-im && docker compose --env-file .env.ch09 up -d --no-deps im-business"

step "健康探针（轮询 120s，HTTP <500 即存活——actuator 401 亦算存活）"
for i in $(seq 1 24); do
  sleep 5
  code=$(ssh "$N132" "curl -s -o /dev/null -w '%{http_code}' -m 3 http://127.0.0.1:8083/api/server-ack-simple/health || true")
  if [ -n "$code" ] && [ "$code" -lt 500 ] 2>/dev/null; then
    echo "健康探针通过（HTTP $code）"; exit 0
  fi
done
echo "FATAL: business 健康探针超时"; exit 1
