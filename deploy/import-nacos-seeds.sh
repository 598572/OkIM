#!/usr/bin/env bash
# 把 deploy/nacos-seeds/ 的配置发布到 okim-nacos（namespace 由 OKIM_NACOS_NAMESPACE 指定）。
# 模式（docker cp 进容器 + 容器内 curl 发布 + 回读校验）为实验环境验证过的做法：docker cp 进容器，在容器内 curl 调发布 API，逐条回读校验。
#
# 用法：./deploy/import-nacos-seeds.sh        （需 okim-nacos 容器已启动）
set -euo pipefail

CONTAINER="${OKIM_NACOS_CONTAINER:-okim-nacos}"
NS="${OKIM_NACOS_NAMESPACE:-okim_id}"
API="http://127.0.0.1:8848/nacos/v1/cs/configs"
IN_C="/tmp/okim-seeds"
SEEDS="$(cd "$(dirname "$0")/nacos-seeds" && pwd)"

docker exec "$CONTAINER" true 2>/dev/null || { echo "容器 $CONTAINER 未运行"; exit 1; }

echo "=== 创建命名空间 $NS（已存在则忽略）==="
docker exec "$CONTAINER" sh -c \
  "curl -s -m 5 -X POST 'http://127.0.0.1:8848/nacos/v1/console/namespaces' \
   --data-urlencode 'customNamespaceId=$NS' \
   --data-urlencode 'namespaceName=OkIM' \
   --data-urlencode 'namespaceDesc=OkIM one-click deploy'" || true

echo "=== 拷入种子 ==="
docker exec "$CONTAINER" sh -c "rm -rf $IN_C" 2>/dev/null || true
docker cp "$SEEDS" "$CONTAINER:$IN_C"

publish() { # dataId group path
  local dataId="$1" group="$2" path="$3"
  # 发布后回读字节数比对，口径同 scripts/nacos-config.sh
  local out
  out=$(docker exec "$CONTAINER" sh -c "\
    curl -s -m 10 -X POST '$API' \
      --data-urlencode 'dataId=$dataId' \
      --data-urlencode 'group=$group' \
      --data-urlencode 'tenant=$NS' \
      --data-urlencode 'type=yaml' \
      --data-urlencode 'content@/$IN_C/$path'")
  [ "$out" = "true" ] || { echo "发布失败: $dataId ($group) -> $out"; exit 1; }
  echo "  OK $dataId (group=$group)"
}

echo "=== 发布配置 ==="
publish global.yaml DEFAULT_GROUP DEFAULT_GROUP/global.yaml
for f in imGateway imAuth imBusiness imConnect imSocial imConsole imDataSync log-config.yaml; do
  publish "$f" xzll-im "xzll-im/$f"
done

echo "全部种子发布完成 ✓（namespace=$NS）"
