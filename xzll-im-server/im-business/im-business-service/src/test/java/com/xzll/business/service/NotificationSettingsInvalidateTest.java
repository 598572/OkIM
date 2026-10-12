package com.xzll.business.service;

import com.xzll.business.dto.request.NotificationSettingsAO;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.function.Consumer;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 通知设置多实例缓存失效广播单测：
 * updateSettings 后发布失效事件（其他实例 evict 本地缓存）；订阅回调清本地缓存。
 */
@ExtendWith(MockitoExtension.class)
class NotificationSettingsInvalidateTest {

    @Mock
    private StringRedisTemplate stringRedisTemplate;

    @Mock
    private ValueOperations<String, String> valueOperations;

    @Mock
    private RedissonUtils redissonUtils;

    @InjectMocks
    private NotificationSettingsService service;

    @BeforeEach
    void setUp() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    @Test
    void updateSettings_publishesInvalidateEvent() {
        NotificationSettingsAO ao = new NotificationSettingsAO();
        ao.setPushEnabled(false);

        boolean ok = service.updateSettings("u1", ao);

        assertTrue(ok);
        // 必须发布失效事件到约定 topic
        verify(redissonUtils).publish(
                eq(ImConstant.RedisKeyConstant.NOTIFICATION_SETTINGS_INVALIDATE_TOPIC), eq("u1"));
    }

    @Test
    void subscribedListener_invalidatesLocalCache() {
        // Mockito 纯单测不触发 @PostConstruct，手动订阅
        service.subscribeInvalidate();
        // 捕获订阅时注册的 listener
        org.mockito.ArgumentCaptor<Consumer<String>> captor =
                org.mockito.ArgumentCaptor.forClass(Consumer.class);
        verify(redissonUtils).subscribe(
                eq(ImConstant.RedisKeyConstant.NOTIFICATION_SETTINGS_INVALIDATE_TOPIC), captor.capture());

        // 预热本地缓存（Redis 返回 pushEnabled=false 的 JSON）
        when(valueOperations.get(anyString()))
                .thenReturn("{\"pushEnabled\":false,\"groupPushEnabled\":true,\"c2cPushEnabled\":true,\"showPreview\":true}");
        NotificationSettingsAO first = service.getSettings("u9");
        assertFalse(first.getPushEnabled()); // 已进本地缓存

        // 收到该用户的失效事件 → 本地缓存被清，下次查询回源 Redis
        captor.getValue().accept("u9");
        NotificationSettingsAO second = service.getSettings("u9");
        // 回源后仍读到 Redis 的 false（验证走了 Redis 而非缓存旧对象）
        assertFalse(second.getPushEnabled());
        // 两次查询间 Redis 被读了两次（第一次 miss 回源 + 失效后再回源）
        verify(valueOperations, org.mockito.Mockito.times(2)).get(anyString());
    }

    @Test
    void publishFailure_doesNotBlockUpdate() {
        when(redissonUtils.publish(anyString(), anyString()))
                .thenThrow(new RuntimeException("redis down"));
        NotificationSettingsAO ao = new NotificationSettingsAO();

        boolean ok = service.updateSettings("u2", ao);

        // 广播失败不影响更新结果（本地 invalidate 已做，Redis 已写）
        assertTrue(ok);
    }
}
