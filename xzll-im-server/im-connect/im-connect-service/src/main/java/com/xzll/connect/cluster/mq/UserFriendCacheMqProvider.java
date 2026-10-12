package com.xzll.connect.cluster.mq;

import cn.hutool.json.JSONUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.rocketmq.UserGroupCacheRebuildMessage;
import com.xzll.connect.config.RocketMqConfig;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

/**
 * 用户好友缓存 MQ 提供者（CH7W-057，仿 UserGroupCacheMqProvider）
 * im-connect 发现 user:friends:{userId} 缓存未命中时，发重建消息由 im-business 消费重建。
 */
@Slf4j
@Component
public class UserFriendCacheMqProvider {

    private static final String TAG = "[用户好友缓存MQ提供者]_";

    private static final String CACHE_REBUILD_TOPIC = ImConstant.TopicConstant.USER_FRIEND_CACHE_REBUILD_TOPIC;

    @Resource
    private com.xzll.connect.cluster.mq.RocketMqProducerWrap rocketMqProducerWrap;

    /**
     * 发送好友缓存重建消息
     */
    public boolean sendCacheRebuildMessage(String userId, String reason) {
        boolean result = false;
        try {
            UserGroupCacheRebuildMessage message = UserGroupCacheRebuildMessage.of(userId, reason);
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(message));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.USER_FRIEND_CACHE_REBUILD);
            result = rocketMqProducerWrap.sendClusterEvent(CACHE_REBUILD_TOPIC, clusterEvent, userId);
            log.info("{}发送好友缓存重建消息 - userId:{}, reason:{}, result:{}", TAG, userId, reason, result);
        } catch (Exception e) {
            log.error("{}发送好友缓存重建消息失败 - userId:{}, reason:{}", TAG, userId, reason, e);
        }
        return result;
    }
}
