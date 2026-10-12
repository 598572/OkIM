package com.xzll.connect.consumer;

import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.event.KickEvent;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.netty.channel.LocalChannelManager;
import jakarta.annotation.PostConstruct;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 踢线事件监听器（ch7 登出/踢线事件机制）
 *
 * 订阅 Redis pub/sub 踢线主题（im:kick:event），收到事件后关闭本实例上
 * 该用户的连接；连接关闭后由 channelInactive 触发完整清理链，无需重复清理。
 *
 * 订阅失败不阻塞服务启动（尽力而为通道，可重新部署恢复）。
 */
@Slf4j
@Component
public class KickListener {

    private static final String TAG = "[踢线事件监听器]_";

    @Resource
    private RedissonUtils redissonUtils;

    @PostConstruct
    public void init() {
        try {
            redissonUtils.subscribe(ImConstant.RedisKeyConstant.KICK_TOPIC, this::onKickEvent);
            log.info("{}订阅踢线事件成功，topic: {}", TAG, ImConstant.RedisKeyConstant.KICK_TOPIC);
        } catch (Exception e) {
            log.error("{}订阅踢线事件失败，踢线通道降级为不可用（重新部署可恢复）", TAG, e);
        }
    }

    /**
     * 处理踢线事件：解析事件并关闭本实例上的用户连接。
     * 供订阅回调调用；独立成方法便于单元测试。
     *
     * @param messageJson 事件JSON（KickEvent 格式）
     * @return true=本实例存在该用户连接并已踢除；false=用户不在本实例或事件非法
     */
    public boolean onKickEvent(String messageJson) {
        try {
            KickEvent event = KickEvent.fromJson(messageJson);
            if (event == null) {
                log.warn("{}事件解析失败，忽略：{}", TAG, messageJson);
                return false;
            }

            String userId = event.getUserId();
            boolean kicked = LocalChannelManager.closeChannelByUserId(userId);
            if (kicked) {
                log.info("{}用户{}已在本地踢除，deviceType={}, reason={}",
                        TAG, userId, event.getDeviceType(), event.getReason());
            } else {
                log.debug("{}用户{}不在本实例，忽略", TAG, userId);
            }
            return kicked;
        } catch (Exception e) {
            log.error("{}处理踢线事件失败: {}", TAG, messageJson, e);
            return false;
        }
    }
}
