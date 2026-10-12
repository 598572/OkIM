package com.xzll.common.utils;

import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.redisson.api.RTopic;
import org.redisson.api.RedissonClient;
import org.redisson.api.listener.MessageListener;
import org.redisson.client.codec.StringCodec;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;

/**
 * RedissonUtils Pub/Sub 封装单元测试（ch7 踢线事件通道）
 * 覆盖：publish 返回订阅者数、subscribe 回调消息、publish 异常传播、StringCodec 一致性
 */
class RedissonUtilsPubSubTest {

    private static final String TOPIC = "im:kick:event";

    private RedissonUtils newUtilsWithMockClient(RedissonClient client) {
        RedissonUtils utils = new RedissonUtils();
        ReflectionTestUtils.setField(utils, "redissonClient", client);
        return utils;
    }

    @Test
    void publish_usesStringCodecTopicAndReturnsSubscriberCount() {
        RedissonClient client = mock(RedissonClient.class);
        RTopic topic = mock(RTopic.class);
        when(client.getTopic(eq(TOPIC), eq(StringCodec.INSTANCE))).thenReturn(topic);
        when(topic.publish("{\"userId\":\"1\"}")).thenReturn(3L);

        RedissonUtils utils = newUtilsWithMockClient(client);
        long count = utils.publish(TOPIC, "{\"userId\":\"1\"}");

        assertEquals(3L, count);
        verify(client).getTopic(TOPIC, StringCodec.INSTANCE);
        verify(topic).publish("{\"userId\":\"1\"}");
    }

    @Test
    @SuppressWarnings("unchecked")
    void subscribe_registersListenerAndDeliversMessageViaCallback() {
        RedissonClient client = mock(RedissonClient.class);
        RTopic topic = mock(RTopic.class);
        when(client.getTopic(eq(TOPIC), eq(StringCodec.INSTANCE))).thenReturn(topic);
        doReturn(7).when(topic).addListener(eq(String.class), any(MessageListener.class));

        RedissonUtils utils = newUtilsWithMockClient(client);
        AtomicReference<String> received = new AtomicReference<>();
        int listenerId = utils.subscribe(TOPIC, received::set);

        assertEquals(7, listenerId);
        verify(client).getTopic(TOPIC, StringCodec.INSTANCE);

        // 捕获注册的监听器并手动触发，验证消息正确回调
        ArgumentCaptor<MessageListener> captor = ArgumentCaptor.forClass(MessageListener.class);
        verify(topic).addListener(eq(String.class), captor.capture());
        captor.getValue().onMessage(TOPIC, "{\"userId\":\"2\"}");
        assertEquals("{\"userId\":\"2\"}", received.get());
    }

    @Test
    void publish_redisFailure_propagatesException() {
        RedissonClient client = mock(RedissonClient.class);
        when(client.getTopic(eq(TOPIC), eq(StringCodec.INSTANCE)))
                .thenThrow(new RuntimeException("redis down"));

        RedissonUtils utils = newUtilsWithMockClient(client);
        assertThrows(RuntimeException.class, () -> utils.publish(TOPIC, "x"));
    }

    @Test
    @SuppressWarnings("unchecked")
    void subscribe_redisFailure_propagatesException() {
        RedissonClient client = mock(RedissonClient.class);
        RTopic topic = mock(RTopic.class);
        when(client.getTopic(eq(TOPIC), eq(StringCodec.INSTANCE))).thenReturn(topic);
        when(topic.addListener(eq(String.class), any(MessageListener.class)))
                .thenThrow(new RuntimeException("redis down"));

        RedissonUtils utils = newUtilsWithMockClient(client);
        assertThrows(RuntimeException.class, () -> utils.subscribe(TOPIC, msg -> { }));
    }
}
