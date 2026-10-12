#!/usr/bin/env bash
# OkIM 镜像构建：Maven 打包 → 按 Dockerfile 的 COPY 名拷贝 jar → docker build 8 个镜像。
# 供 deploy/install.sh 调用，也可单独执行。幂等，重复运行安全。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SRV="$ROOT/xzll-im-server"

command -v mvn >/dev/null || { echo "缺少 mvn（JDK 21 + Maven 3.8+）"; exit 1; }
command -v docker >/dev/null || { echo "缺少 docker"; exit 1; }

echo "=== 1/3 Maven 打包（跳过测试）==="
mvn -q -f "$SRV/pom.xml" package -DskipTests
echo "打包完成"

# build_one <模块目录> <Dockerfile路径> <镜像tag>
# jar 名以各 Dockerfile 的 COPY 行为准，动态提取，不硬编码
build_one() {
  local mod="$1" df="$2" image="$3"
  local jar_src copy_name
  jar_src="$(ls -t "$mod"/target/*.jar 2>/dev/null | head -1 || true)"
  [ -z "$jar_src" ] && { echo "!! 未找到 $mod/target 下的 jar"; exit 1; }
  copy_name="$(grep -oE 'COPY +[A-Za-z0-9._-]+\.jar' "$df" | head -1 | awk '{print $2}')"
  [ -z "$copy_name" ] && { echo "!! $df 未找到 COPY <name>.jar 行"; exit 1; }
  cp "$jar_src" "$mod/$copy_name"
  # Dockerfile 引用的其他资源（如 start.sh）也在 src/main/resources 里，一并拷到上下文根
  while read -r extra; do
    case "$extra" in /*|"") continue;; *.jar) continue;; esac
    if [ ! -f "$mod/$extra" ] && [ -f "$mod/src/main/resources/$(basename "$extra")" ]; then
      cp "$mod/src/main/resources/$(basename "$extra")" "$mod/$extra"
    fi
  done < <(grep -oE 'COPY +[A-Za-z0-9._/-]+' "$df" | awk '{print $2}')
  docker build -q -f "$df" "$mod" -t "$image" >/dev/null
  echo "  OK $image"
}

echo "=== 2/3 构建 Java 服务镜像 ==="
build_one "$SRV/im-gateway"                          "$SRV/im-gateway/src/main/resources/Dockerfile"                          okim-gateway:latest
build_one "$SRV/im-auth"                             "$SRV/im-auth/src/main/resources/Dockerfile"                             okim-auth:latest
build_one "$SRV/im-business/im-business-service"     "$SRV/im-business/im-business-service/src/main/resources/Dockerfile"     okim-business:latest
build_one "$SRV/im-connect/im-connect-service"       "$SRV/im-connect/im-connect-service/src/main/resources/Dockerfile"       okim-connect:latest
build_one "$SRV/im-social/im-social-service"         "$SRV/im-social/im-social-service/src/main/resources/Dockerfile"         okim-social:latest
build_one "$SRV/im-console/im-console-service"       "$SRV/im-console/im-console-service/src/main/resources/Dockerfile"       okim-console:latest
build_one "$SRV/im-data-sync"                        "$SRV/im-data-sync/src/main/resources/Dockerfile"                        okim-data-sync:latest

echo "=== 3/3 构建 AI 服务镜像 ==="
docker build -q "$ROOT/xzll-im-ai-service" -t okim-ai-service:latest >/dev/null
echo "  OK okim-ai-service:latest"

echo "全部镜像构建完成 ✓"
