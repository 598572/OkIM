package com.xzll.business.service.impl;

import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RBucket;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;

/**
 * ch08批B1(R03)：已读水位服务——Lua 只升不降 + 读取容错。
 */
@ExtendWith(MockitoExtension.class)
class ChatReadWatermarkServiceTest {

    @Mock
    private RedissonUtils redissonUtils;

    @Mock
    private RedissonClient redissonClient;

    @InjectMocks
    private ChatReadWatermarkService service;

    @Test
    void recordWatermark_usesSetIfGreaterLua_withTtl() {
        when(redissonUtils.executeLuaScriptAsLongWithStringCodec(anyString(), anyList(), any(Object[].class))).thenReturn(1L);

        assertTrue(service.recordWatermark("chat-1", "u2", "2000"));

        ArgumentCaptor<String> script = ArgumentCaptor.forClass(String.class);
        org.mockito.Mockito.verify(redissonUtils)
            .executeLuaScriptAsLongWithStringCodec(script.capture(), anyList(), any(Object[].class));
        assertTrue(script.getValue().contains("nv > cur"), "水位必须只升不降");
        assertTrue(script.getValue().contains("'EX'"), "水位键必须带 TTL");
    }

    @Test
    void recordWatermark_blankInput_rejected() {
        assertFalse(service.recordWatermark("", "u2", "2000"));
        assertFalse(service.recordWatermark("chat-1", "u2", null));
    }

    @Test
    @SuppressWarnings("unchecked")
    void getWatermark_parsesValue() {
        @SuppressWarnings("unchecked")
        RBucket<String> bucket = org.mockito.Mockito.mock(RBucket.class);
        org.mockito.Mockito.doReturn(bucket).when(redissonClient).getBucket(anyString(), eq(StringCodec.INSTANCE));
        when(bucket.get()).thenReturn("2000");

        assertEquals(2000L, service.getWatermark("chat-1", "u2"));
    }

    @Test
    @SuppressWarnings("unchecked")
    void getWatermark_missing_returnsZero() {
        @SuppressWarnings("unchecked")
        RBucket<String> bucket = org.mockito.Mockito.mock(RBucket.class);
        org.mockito.Mockito.doReturn(bucket).when(redissonClient).getBucket(anyString(), eq(StringCodec.INSTANCE));
        when(bucket.get()).thenReturn(null);

        assertEquals(0L, service.getWatermark("chat-1", "u2"));
    }

    @Test
    @SuppressWarnings("unchecked")
    void getWatermark_redisDown_failsSafeToZero() {
        @SuppressWarnings("unchecked")
        RBucket<String> bucket = org.mockito.Mockito.mock(RBucket.class);
        org.mockito.Mockito.doReturn(bucket).when(redissonClient).getBucket(anyString(), eq(StringCodec.INSTANCE));
        when(bucket.get()).thenThrow(new RuntimeException("redis down"));

        assertEquals(0L, service.getWatermark("chat-1", "u2"), "读取失败退化为无水位（修复前行为）");
    }
}
