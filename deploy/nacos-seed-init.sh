#!/bin/sh
# Nacos 种子导入（compose 一次性容器版）：在 okim 网络内直连 okim-nacos。
# 挂载点：/seeds（deploy/nacos-seeds 只读）。命名空间经环境变量 OKIM_NACOS_NAMESPACE 注入。
set -eu
NS="${OKIM_NACOS_NAMESPACE:-okim_id}"
API="http://okim-nacos:8848/nacos/v1/cs/configs"
NS_API="http://okim-nacos:8848/nacos/v1/console/namespaces"

# 等 Nacos 就绪（健康检查之外的双重保险）
i=0; until curl -sf -m 3 "$NS_API?pageSize=1&pageNo=1" >/dev/null; do
  i=$((i+1)); [ $i -gt 30 ] && { echo "Nacos 90s 未就绪，退出"; exit 1; }
  sleep 3
done

echo "创建命名空间 $NS（已存在则忽略）"
curl -s -m 5 -X POST "$NS_API" \
  --data-urlencode "customNamespaceId=$NS" \
  --data-urlencode "namespaceName=OkIM" \
  --data-urlencode "namespaceDesc=OkIM one-click deploy" || true

publish() { # dataId group path
  out=$(curl -s -m 10 -X POST "$API" \
    --data-urlencode "dataId=$1" \
    --data-urlencode "group=$2" \
    --data-urlencode "tenant=$NS" \
    --data-urlencode "type=yaml" \
    --data-urlencode "content@$3")
  [ "$out" = "true" ] || { echo "发布失败: $1 ($2) -> $out"; exit 1; }
  echo "  OK $1 (group=$2)"
}

echo "=== 发布 Nacos 种子 ==="
publish global.yaml DEFAULT_GROUP /seeds/DEFAULT_GROUP/global.yaml
for f in imGateway imAuth imBusiness imConnect imSocial imConsole imDataSync log-config.yaml; do
  publish "$f" xzll-im "/seeds/xzll-im/$f"
done
echo "种子发布完成 ✓"
