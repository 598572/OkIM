package com.xzll.business.cluster.consumer;

import cn.hutool.json.JSONUtil;
import com.xzll.business.config.nacos.RocketMqConfig;
import com.xzll.business.service.AssistantIndexService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.rocketmq.RocketMQOrderConsumerListener;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.apache.rocketmq.client.consumer.DefaultMQPushConsumer;
import org.apache.rocketmq.common.consumer.ConsumeFromWhere;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.stereotype.Component;

import java.util.Map;

/**
 * 助手索引事件消费者（CH12-B）：消费落库后通知/失效事件，登记待索引标记。
 *
 * 消费范式与 GroupMsgEventConsumer 一致（InitializingBean + DefaultMQPushConsumer）。
 * 事件只带定位字段；登记失败不抛（补偿回填兜底），不影响其他业务消费组。
 */
@Slf4j
@Component
public class AssistantIndexEventConsumer implements InitializingBean {

    private static final String CONSUMER_GROUP = "ASSISTANT_INDEX_CONSUMER_GROUP";

    @Resource
    private RocketMqConfig rocketMqConfig;

    @Resource
    private AssistantIndexService assistantIndexService;

    private DefaultMQPushConsumer consumer;

    @Override
    public void afterPropertiesSet() throws Exception {
        consumer = new DefaultMQPushConsumer(CONSUMER_GROUP);
        consumer.setNamesrvAddr(rocketMqConfig.getServerAddr());
        consumer.setConsumeFromWhere(ConsumeFromWhere.CONSUME_FROM_LAST_OFFSET);
        try {
            consumer.subscribe(ImConstant.TopicConstant.XZLL_ASSISTANT_TOPIC, "*");
        } catch (Exception e) {
            log.error("助手索引消费者订阅失败", e);
            return;
        }
        consumer.registerMessageListener(new RocketMQOrderConsumerListener(this::handleEvent));
        consumer.start();
        log.info("助手索引事件消费者已启动 topic={}", ImConstant.TopicConstant.XZLL_ASSISTANT_TOPIC);
    }

    @SuppressWarnings("unchecked")
    public void handleEvent(String topicName, ClusterEvent clusterEvent) {
        Integer eventType = clusterEvent.getClusterEventType();
        try {
            Map<String, Object> data = JSONUtil.toBean(clusterEvent.getData(), Map.class);
            String chatId = String.valueOf(data.get("chatId"));
            String chatType = String.valueOf(data.getOrDefault("chatType", "C2C"));
            String msgId = String.valueOf(data.get("msgId"));
            Long msgCreateTime = data.get("msgCreateTime") instanceof Number n ? n.longValue() : 0L;
            long version = data.get("version") instanceof Number n ? n.longValue() : 1L;

            if (eventType == ImConstant.ClusterEventTypeConstant.ASSISTANT_INDEX_NOTIFY) {
                assistantIndexService.handleNotify(chatId, chatType, msgId, msgCreateTime, version);
            } else if (eventType == ImConstant.ClusterEventTypeConstant.ASSISTANT_INDEX_INVALIDATE) {
                assistantIndexService.handleInvalidate(chatId, chatType, msgId, msgCreateTime, version);
            } else {
                log.warn("助手索引消费者收到未知事件类型: {}", eventType);
            }
        } catch (Exception e) {
            // 单条登记失败不阻塞队列：补偿回填扫描兜底
            log.warn("助手索引事件处理失败 eventType={}", eventType, e);
        }
    }
}
