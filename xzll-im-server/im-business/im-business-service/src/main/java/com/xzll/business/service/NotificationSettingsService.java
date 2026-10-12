package com.xzll.business.service;

import cn.hutool.json.JSONUtil;
import com.github.benmanes.caffeine.cache.Cache;
import com.github.benmanes.caffeine.cache.Caffeine;
import com.xzll.business.dto.request.NotificationSettingsAO;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.utils.RedissonUtils;
import jakarta.annotation.PostConstruct;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.concurrent.TimeUnit;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 通知设置业务逻辑服务
 * 使用Redis存储用户推送偏好设置
 * P1-2: 添加Caffeine本地缓存，减少Redis查询频率
 * ch7: 多实例缓存失效广播——updateSettings 后经 Redis pub/sub 广播 userId，
 *      各实例订阅并 evict 本地缓存（复用踢线通道的 RTopic 机制）。
 */
@Slf4j
@Service
public class NotificationSettingsService {

    private static final String SETTINGS_KEY_PREFIX = "push:notification_settings:";
    /** 设置缓存有效期30天 */
    private static final long SETTINGS_TTL_DAYS = 30;

    /**
     * P1-2: 本地缓存（TTL 5分钟），避免高频Redis查询
     * 场景：群消息推送时，500人群 → 500次isPushAllowed → 原先500次Redis GET
     * 优化后：首次查Redis并缓存，后续4分钟59秒内均命中本地缓存
     */
    private final Cache<String, NotificationSettingsAO> localCache = Caffeine.newBuilder()
            .expireAfterWrite(5, TimeUnit.MINUTES)
            .maximumSize(10_000)
            .build();

    @Resource
    private StringRedisTemplate stringRedisTemplate;

    @Resource
    private RedissonUtils redissonUtils;

    /** 测试可见的本地缓存大小 */
    long getLocalCacheSize() {
        return localCache.estimatedSize();
    }

    /** 订阅失效广播：收到 userId 即 evict 本地缓存（多实例同步） */
    @PostConstruct
    void subscribeInvalidate() {
        try {
            redissonUtils.subscribe(
                    ImConstant.RedisKeyConstant.NOTIFICATION_SETTINGS_INVALIDATE_TOPIC,
                    userId -> {
                        localCache.invalidate(userId);
                        log.debug("[NotificationSettings] 收到失效广播，已清本地缓存: userId={}", userId);
                    });
        } catch (Exception e) {
            // 订阅失败不阻塞服务启动（退化为单实例失效 + TTL 5 分钟自然过期）
            log.error("[NotificationSettings] 订阅失效广播失败（退化为 TTL 失效）", e);
        }
    }

    /**
     * 获取用户通知设置
     * P1-2优化：先查本地缓存，未命中再查Redis并写入缓存
     *
     * @param userId 用户ID
     * @return 通知设置，不存在则返回默认设置
     */
    public NotificationSettingsAO getSettings(String userId) {
        // P1-2: 先查本地缓存
        NotificationSettingsAO cached = localCache.getIfPresent(userId);
        if (cached != null) {
            log.debug("[NotificationSettings] 本地缓存命中: userId={}", userId);
            return cached;
        }

        try {
            String key = SETTINGS_KEY_PREFIX + userId;
            String json = stringRedisTemplate.opsForValue().get(key);

            if (json != null && !json.isEmpty()) {
                NotificationSettingsAO settings = JSONUtil.toBean(json, NotificationSettingsAO.class);
                // P1-2: 写入本地缓存
                localCache.put(userId, settings);
                log.debug("[NotificationSettings] 获取用户通知设置(Redis): userId={}, pushEnabled={}, groupPush={}",
                    userId, settings.getPushEnabled(), settings.getGroupPushEnabled());
                return settings;
            }

            // 无设置记录，返回默认设置（也缓存，避免反复查Redis）
            NotificationSettingsAO defaultSettings = new NotificationSettingsAO();
            localCache.put(userId, defaultSettings);
            log.debug("[NotificationSettings] 用户无自定义设置，返回默认(已缓存): userId={}", userId);
            return defaultSettings;

        } catch (Exception e) {
            log.error("[NotificationSettings] 获取通知设置失败: userId={}", userId, e);
            return new NotificationSettingsAO();
        }
    }

    /**
     * 更新用户通知设置
     * P1-2优化：更新Redis后立即失效本地缓存
     *
     * @param userId   用户ID
     * @param settings 通知设置
     * @return true=更新成功
     */
    public boolean updateSettings(String userId, NotificationSettingsAO settings) {
        try {
            String key = SETTINGS_KEY_PREFIX + userId;
            String json = JSONUtil.toJsonStr(settings);

            stringRedisTemplate.opsForValue().set(key, json, SETTINGS_TTL_DAYS, TimeUnit.DAYS);

            // P1-2: 更新后失效本地缓存（下次查询时重新从Redis加载）
            localCache.invalidate(userId);

            // ch7: 广播失效事件，其他 im-business 实例同步 evict 本地缓存
            try {
                redissonUtils.publish(
                        ImConstant.RedisKeyConstant.NOTIFICATION_SETTINGS_INVALIDATE_TOPIC, userId);
            } catch (Exception ex) {
                // 广播失败不影响更新（本实例已失效，其他实例靠 TTL 5 分钟兜底）
                log.warn("[NotificationSettings] 失效广播失败（其他实例靠 TTL 兜底）: userId={}", userId, ex);
            }

            log.info("[NotificationSettings] 更新用户通知设置: userId={}, pushEnabled={}, groupPush={}, c2cPush={}",
                userId, settings.getPushEnabled(), settings.getGroupPushEnabled(), settings.getC2cPushEnabled());
            return true;

        } catch (Exception e) {
            log.error("[NotificationSettings] 更新通知设置失败: userId={}", userId, e);
            return false;
        }
    }

    /**
     * 判断用户是否允许推送（综合判断总开关和消息类型开关）
     *
     * @param userId    用户ID
     * @param msgType   消息类型: "group" / "c2c"
     * @return true=允许推送
     */
    public boolean isPushAllowed(String userId, String msgType) {
        NotificationSettingsAO settings = getSettings(userId);

        // 总开关
        if (!Boolean.TRUE.equals(settings.getPushEnabled())) {
            return false;
        }

        // 免打扰时段判断
        if (isInQuietHours(settings)) {
            return false;
        }

        // 消息类型开关
        if ("group".equals(msgType)) {
            return Boolean.TRUE.equals(settings.getGroupPushEnabled());
        } else if ("c2c".equals(msgType)) {
            return Boolean.TRUE.equals(settings.getC2cPushEnabled());
        }

        return true;
    }

    /**
     * 判断当前时间是否在免打扰时段内
     */
    private boolean isInQuietHours(NotificationSettingsAO settings) {
        if (settings.getQuietHoursStart() == null || settings.getQuietHoursEnd() == null) {
            return false;
        }

        try {
            java.time.LocalTime now = java.time.LocalTime.now();
            java.time.LocalTime start = java.time.LocalTime.parse(settings.getQuietHoursStart());
            java.time.LocalTime end = java.time.LocalTime.parse(settings.getQuietHoursEnd());

            if (start.isBefore(end)) {
                // 同日免打扰: 22:00 ~ 23:59 或 00:00 ~ 07:00
                return !now.isBefore(start) && !now.isAfter(end);
            } else {
                // 跨日免打扰: 22:00 ~ 次日07:00
                return !now.isBefore(start) || !now.isAfter(end);
            }
        } catch (Exception e) {
            log.warn("[NotificationSettings] 免打扰时间解析失败: start={}, end={}",
                settings.getQuietHoursStart(), settings.getQuietHoursEnd(), e);
            return false;
        }
    }

    /**
     * 删除用户通知设置（注销时调用）
     *
     * @param userId 用户ID
     */
    public void deleteSettings(String userId) {
        try {
            String key = SETTINGS_KEY_PREFIX + userId;
            stringRedisTemplate.delete(key);
            // P1-2: 删除后失效本地缓存
            localCache.invalidate(userId);
            log.info("[NotificationSettings] 删除用户通知设置: userId={}", userId);
        } catch (Exception e) {
            log.error("[NotificationSettings] 删除通知设置失败: userId={}", userId, e);
        }
    }
}
