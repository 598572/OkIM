package com.xzll.business.consumer;

import cn.hutool.json.JSONUtil;
import com.xzll.business.service.UserFriendCacheService;
import com.xzll.business.config.nacos.RocketMqConfig;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.rocketmq.UserGroupCacheRebuildMessage;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.apache.rocketmq.client.consumer.DefaultMQPushConsumer;
import org.apache.rocketmq.client.consumer.listener.ConsumeConcurrentlyContext;
import org.apache.rocketmq.client.consumer.listener.ConsumeConcurrentlyStatus;
import org.apache.rocketmq.client.consumer.listener.MessageListenerConcurrently;
import org.apache.rocketmq.common.consumer.ConsumeFromWhere;
import org.apache.rocketmq.common.message.MessageExt;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.stereotype.Component;

import java.util.List;

/**
 * 用户好友缓存重建消费者（im-business，CH7W-057，仿 UserGroupCacheRebuildConsumer）
 * 消费 im-connect 发来的好友缓存重建消息，查库写入 Redis user:friends:{userId}。
 */
@Slf4j
@Component
public class UserFriendCacheRebuildConsumer implements InitializingBean {

    private static final String TAG = "[用户好友缓存重建消费者]_";
    private static final String REBUILD_TOPIC = ImConstant.TopicConstant.USER_FRIEND_CACHE_REBUILD_TOPIC;
    private static final String CONSUMER_GROUP = ImConstant.ConsumerGroupConstant.USER_FRIEND_CACHE_REBUILD_CONSUMER;

    @Resource
    private UserFriendCacheService userFriendCacheService;

    @Resource
    private RocketMqConfig rocketMqConfig;

    private DefaultMQPushConsumer consumer;

    @Override
    public void afterPropertiesSet() throws Exception {
        consumer = new DefaultMQPushConsumer(CONSUMER_GROUP);
        consumer.setNamesrvAddr(rocketMqConfig.getServerAddr());
        consumer.setConsumeFromWhere(ConsumeFromWhere.CONSUME_FROM_LAST_OFFSET);
        consumer.subscribe(REBUILD_TOPIC, "*");
        consumer.registerMessageListener(new MessageListenerConcurrently() {
            @Override
            public ConsumeConcurrentlyStatus consumeMessage(
                    List<MessageExt> msgs, ConsumeConcurrentlyContext context) {
                for (MessageExt msg : msgs) {
                    try {
                        ClusterEvent clusterEvent = JSONUtil.toBean(
                                new String(msg.getBody()), ClusterEvent.class);
                        if (clusterEvent == null
                                || clusterEvent.getClusterEventType() != ImConstant.ClusterEventTypeConstant.USER_FRIEND_CACHE_REBUILD) {
                            continue;
                        }
                        UserGroupCacheRebuildMessage message = JSONUtil.toBean(
                                clusterEvent.getData(), UserGroupCacheRebuildMessage.class);
                        if (message == null || message.getUserId() == null) {
                            continue;
                        }
                        log.info("{}收到好友缓存重建消息 - userId:{}, reason:{}",
                                TAG, message.getUserId(), message.getReason());
                        userFriendCacheService.refreshUserFriendsCache(message.getUserId());
                    } catch (Exception e) {
                        log.error("{}消费好友缓存重建消息异常: {}", TAG, e.getMessage(), e);
                    }
                }
                return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
            }
        });
        consumer.start();
        log.info("{}好友缓存重建消费者已启动 - topic:{}", TAG, REBUILD_TOPIC);
    }
}
