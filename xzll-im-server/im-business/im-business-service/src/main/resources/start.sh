#!/bin/bash
# 等待 Nacos 就绪后再启动应用，避免开机时注册失败

NACOS_ADDR="${NACOS_SERVER_ADDR:-hadoop01:8848}"
MAX_WAIT=120
WAITED=0

echo "等待 Nacos (${NACOS_ADDR}) 就绪..."
# Nacos 开启鉴权后该接口返回 403，curl -sf 会误判为不可达。
# 任何 HTTP 状态码（403/401/404 等）都视为服务可达，避免每次重启干等 120s。
while :; do
    CODE=$(curl -s -o /dev/null -m 3 -w "%{http_code}" "http://${NACOS_ADDR}/nacos/v1/ns/service/list?pageNo=1&pageSize=1" 2>/dev/null)
    if [ -n "$CODE" ] && [ "$CODE" != "000" ]; then
        break
    fi
    sleep 3
    WAITED=$((WAITED + 3))
    if [ $WAITED -ge $MAX_WAIT ]; then
        echo "警告: 等待 Nacos 超时 (${MAX_WAIT}s)，仍然尝试启动"
        break
    fi
    echo "等待 Nacos... (${WAITED}s/${MAX_WAIT}s)"
done
echo "Nacos 已就绪，启动应用"

# MQ 客户端唯一实例名（治本 clientId 撞车）：host 网络下两台容器 hostname/IP 相同、java 均为 PID 1，
# RocketMQ 默认 clientId 退化成同一个（如 172.17.0.1@1）→ 平均分配重平衡双双自认 0 号消费者，
# q2/q3 成无主队列永久饿死（2026-08-18 实锤）。rocketmq.client.name 系统属性会覆盖所有
# DefaultMQPushConsumer 的 instanceName。宿主 IP 前缀保证跨机唯一，随机后缀保证本机重复启动也唯一。
RMQ_CLIENT_NAME="$(hostname -I 2>/dev/null | awk '{print $1}')-${RANDOM}"
echo "RocketMQ client instanceName: ${RMQ_CLIENT_NAME}"

exec java \
    -Drocketmq.client.name="${RMQ_CLIENT_NAME}" \
    --add-opens java.base/java.nio=ALL-UNNAMED \
    --add-opens java.base/java.lang=ALL-UNNAMED \
    --add-opens java.base/java.util=ALL-UNNAMED \
    --add-opens java.base/java.lang.reflect=ALL-UNNAMED \
    --add-opens java.base/java.text=ALL-UNNAMED \
    --add-opens java.desktop/java.awt.font=ALL-UNNAMED \
    --add-opens java.xml/javax.xml.bind=ALL-UNNAMED \
    --add-opens java.xml/javax.xml.bind.annotation=ALL-UNNAMED \
    --add-opens java.xml/javax.xml.bind.util=ALL-UNNAMED \
    --add-opens java.xml/javax.xml.bind.helpers=ALL-UNNAMED \
    --add-opens java.xml/javax.xml.bind.annotation.adapters=ALL-UNNAMED \
    --add-opens java.xml/javax.xml.bind.attachment=ALL-UNNAMED \
    --add-opens java.xml/javax.xml.bind.spi=ALL-UNNAMED \
    ${JAVA_OPTS} \
    -jar /im-business-service.jar
