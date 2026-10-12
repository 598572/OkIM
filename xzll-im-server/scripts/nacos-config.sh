#!/usr/bin/env bash
# Nacos 配置中心读写脚本（ch08 沉淀的标准方式，替代手工网页操作）。
#
# 依赖：curl、python3（做 URL 编码与 md5 校验）。
# 凭据：同目录 .nacos.env（gitignored，0600），内容：
#   NACOS_ADDR=192.168.1.132:8848
#   NACOS_NAMESPACE=test_id
#   NACOS_USERNAME=nacos
#   NACOS_PASSWORD=...
#
# 用法：
#   nacos-config.sh list [group]                     # 列出命名空间全部 dataId
#   nacos-config.sh get <dataId> [group] [-o file]   # 读配置（默认 group=xzll-im）
#   nacos-config.sh set <dataId> <file> [group]      # 发布配置；先自动备份到 scripts/.nacos-backups/
#   nacos-config.sh backup <dataId> [group]          # 仅备份
#
# 示例：
#   ./nacos-config.sh get imBusiness
#   ./nacos-config.sh set imBusiness ./imBusiness_new.yaml
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
[ -f "$SCRIPT_DIR/.nacos.env" ] && . "$SCRIPT_DIR/.nacos.env"
NACOS_ADDR="${NACOS_ADDR:?需在 $SCRIPT_DIR/.nacos.env 配置 NACOS_ADDR}"
NACOS_NAMESPACE="${NACOS_NAMESPACE:?需配置 NACOS_NAMESPACE}"
NACOS_USERNAME="${NACOS_USERNAME:-nacos}"
NACOS_PASSWORD="${NACOS_PASSWORD:?需配置 NACOS_PASSWORD}"
DEFAULT_GROUP="xzll-im"
BACKUP_DIR="$SCRIPT_DIR/.nacos-backups"

nacos_login() {
  curl -s -m 8 -X POST "http://$NACOS_ADDR/nacos/v1/auth/login" \
    --data-urlencode "username=$NACOS_USERNAME" \
    --data-urlencode "password=$NACOS_PASSWORD" |
    python3 -c "import sys,json;print(json.load(sys.stdin)['accessToken'])"
}

TOKEN=$(nacos_login)

cmd="${1:-}"; shift || true
case "$cmd" in
  list)
    GROUP="${1:-}"
    curl -s -m 8 "http://$NACOS_ADDR/nacos/v1/cs/configs?search=accurate&dataId=&group=$GROUP&pageNo=1&pageSize=100&tenant=$NACOS_NAMESPACE&accessToken=$TOKEN" |
      python3 -c "import sys,json;d=json.load(sys.stdin);[print(i['dataId'],'|',i['group']) for i in d.get('pageItems',[])]"
    ;;
  get)
    DATA_ID="$1"; GROUP="${2:-$DEFAULT_GROUP}"; OUT="${3:-}"
    URL="http://$NACOS_ADDR/nacos/v1/cs/configs?dataId=$DATA_ID&group=$GROUP&tenant=$NACOS_NAMESPACE&accessToken=$TOKEN"
    if [ -n "$OUT" ]; then
      curl -s -m 8 "$URL" > "$OUT" && echo "已写入 $OUT ($(wc -c < "$OUT") 字节)"
    else
      curl -s -m 8 "$URL"
    fi
    ;;
  backup)
    DATA_ID="$1"; GROUP="${2:-$DEFAULT_GROUP}"
    mkdir -p "$BACKUP_DIR"
    TS=$(date +%Y%m%d-%H%M%S)
    OUT="$BACKUP_DIR/${DATA_ID}.${GROUP}.${TS}.yaml"
    curl -s -m 8 "http://$NACOS_ADDR/nacos/v1/cs/configs?dataId=$DATA_ID&group=$GROUP&tenant=$NACOS_NAMESPACE&accessToken=$TOKEN" > "$OUT"
    echo "已备份: $OUT ($(wc -c < "$OUT") 字节)"
    ;;
  set)
    DATA_ID="$1"; FILE="$2"; GROUP="${3:-$DEFAULT_GROUP}"
    [ -f "$FILE" ] || { echo "文件不存在: $FILE"; exit 1; }
    mkdir -p "$BACKUP_DIR"
    TS=$(date +%Y%m%d-%H%M%S)
    OLD="$BACKUP_DIR/${DATA_ID}.${GROUP}.${TS}.before.yaml"
    curl -s -m 8 "http://$NACOS_ADDR/nacos/v1/cs/configs?dataId=$DATA_ID&group=$GROUP&tenant=$NACOS_NAMESPACE&accessToken=$TOKEN" > "$OLD"
    echo "发布前备份: $OLD ($(wc -c < "$OLD") 字节)"
    HTTP_CODE=$(curl -s -o /tmp/nacos_set_resp.txt -w "%{http_code}" -m 10 -X POST \
      "http://$NACOS_ADDR/nacos/v1/cs/configs" \
      --data-urlencode "dataId=$DATA_ID" \
      --data-urlencode "group=$GROUP" \
      --data-urlencode "tenant=$NACOS_NAMESPACE" \
      --data-urlencode "type=yaml" \
      --data-urlencode "content@$FILE" \
      --data-urlencode "accessToken=$TOKEN")
    RESP=$(cat /tmp/nacos_set_resp.txt)
    [ "$HTTP_CODE" = "200" ] && [ "$RESP" = "true" ] || { echo "发布失败 http=$HTTP_CODE resp=$RESP"; exit 1; }
    # 回读校验
    curl -s -m 8 "http://$NACOS_ADDR/nacos/v1/cs/configs?dataId=$DATA_ID&group=$GROUP&tenant=$NACOS_NAMESPACE&accessToken=$TOKEN" > /tmp/nacos_readback.yaml
    if diff -q "$FILE" /tmp/nacos_readback.yaml >/dev/null; then
      echo "发布成功且回读一致: $DATA_ID ($GROUP)"
    else
      echo "警告: 发布后回读与本地文件不一致，请人工核对！"
      diff "$FILE" /tmp/nacos_readback.yaml | head -20
      exit 1
    fi
    ;;
  *)
    grep '^#   nacos-config.sh' "$0" | sed 's/^# *//'
    exit 1
    ;;
esac
