package com.xzll.business.cluster.consumer;

import com.xzll.business.config.nacos.RocketMqConfig;
import com.xzll.business.service.VideoCallService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.rocketmq.RocketMQOrderConsumerListener;
import lombok.extern.slf4j.Slf4j;
import org.apache.rocketmq.client.consumer.DefaultMQPushConsumer;
import org.apache.rocketmq.client.exception.MQClientException;
import org.apache.rocketmq.common.consumer.ConsumeFromWhere;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.Objects;

/**
 * @Author: hzz
 * @Date: 2026/08/13
 * @Description: 通话超时延迟消息消费者（feat-call-c2c-experience design D3）。
 * initiateCall 发的 60s 延迟消息到点投递至此，调 VideoCallService.onTimeout 判 status=0 则置未接来电。
 */
@Slf4j
@Component
public class VideoCallTimeoutConsumer implements InitializingBean {

    private static final String TAG = "[VideoCall超时消费者]";
    private static final String TOPIC = ImConstant.TopicConstant.XZLL_VIDEOCALL_TOPIC;
    private static final String CONSUMER_GROUP = "VIDEO_CALL_TIMEOUT_CONSUMER_GROUP";

    @Resource
    private RocketMqConfig rocketMqConfig;

    @Resource
    private VideoCallService videoCallService;

    private DefaultMQPushConsumer consumer;

    @Override
    public void afterPropertiesSet() throws Exception {
        consumer = new DefaultMQPushConsumer(CONSUMER_GROUP);
        consumer.setNamesrvAddr(rocketMqConfig.getServerAddr());

        RocketMqConfig.ConsumerConfig consumerConfig = rocketMqConfig.getConsumer();
        if (consumerConfig != null) {
            consumer.setConsumeThreadMin(consumerConfig.getConsumeThreadMin());
            consumer.setConsumeThreadMax(consumerConfig.getConsumeThreadMax());
            consumer.setMaxReconsumeTimes(consumerConfig.getMaxReconsumeTimes());
            consumer.setConsumeMessageBatchMaxSize(consumerConfig.getConsumeMessageBatchMaxSize());
            consumer.setConsumeTimeout(consumerConfig.getConsumeTimeout());
        }
        consumer.setConsumeFromWhere(ConsumeFromWhere.CONSUME_FROM_LAST_OFFSET);

        try {
            consumer.subscribe(TOPIC, "*");
            log.info("{}订阅Topic成功: {}", TAG, TOPIC);
            consumer.registerMessageListener(new RocketMQOrderConsumerListener(this::handleEvent));
            consumer.start();
            log.info("{}初始化完成，开始监听主题: {}, Consumer Group: {}",
                    TAG, TOPIC, CONSUMER_GROUP);
        } catch (MQClientException e) {
            log.error("{}初始化失败", TAG, e);
            throw e;
        }
    }

    /**
     * 处理通话超时事件（顺序消费）
     */
    public void handleEvent(String topicName, ClusterEvent clusterEvent) {
        if (clusterEvent == null || clusterEvent.getClusterEventType() == null) {
            log.warn("{}缺少 clusterEventType，忽略", TAG);
            return;
        }
        if (Objects.equals(clusterEvent.getClusterEventType(),
                ImConstant.ClusterEventTypeConstant.VIDEO_CALL_TIMEOUT)) {
            String callId = clusterEvent.getData();
            log.info("{}收到通话超时判定: callId={}", TAG, callId);
            try {
                videoCallService.onTimeout(callId);
            } catch (Exception e) {
                log.error("{}超时判定异常: callId={}", TAG, callId, e);
            }
        }
    }
}
