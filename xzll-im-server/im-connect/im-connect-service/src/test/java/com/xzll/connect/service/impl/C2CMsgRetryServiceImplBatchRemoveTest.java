package com.xzll.connect.service.impl;

import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.lang.reflect.Field;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * ch08 v13 单测：dack 删除批量化——缓冲合并为一次批量 Lua；
 * 缓冲满降级同步单条（删除绝不能丢）；批量 Lua 失败降级逐条；停机排空。
 */
class C2CMsgRetryServiceImplBatchRemoveTest {

    private static final String KEYS_A = "C2C_MSG_RETRY_QUEUE";
    private static final String KEYS_B = "C2C_MSG_RETRY_INDEX";

    private C2CMsgRetryServiceImpl service;
    private RedissonUtils redisson;
    private final String singleScript = "SINGLE";
    private final String batchScript = "BATCH";

    @BeforeEach
    void setUp() throws Exception {
        service = new C2CMsgRetryServiceImpl();
        redisson = mock(RedissonUtils.class);
        inject("redissonUtils", redisson);
        inject("removeFromRetryQueueScript", singleScript);
        inject("removeFromRetryQueueBatchScript", batchScript);
    }

    private void inject(String name, Object value) throws Exception {
        Field f = C2CMsgRetryServiceImpl.class.getDeclaredField(name);
        f.setAccessible(true);
        f.set(service, value);
    }

    @Test
    void bufferedRemovesMustFlushAsOneBatchLua() {
        when(redisson.executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(),
                eq("a"), eq("b"), eq("c"))).thenReturn(3L);

        // 入缓冲阶段不得触碰 Redis（dack 是 ws-biz 热路径）
        service.removeFromRetryQueue("a");
        service.removeFromRetryQueue("b");
        service.removeFromRetryQueue("c");
        verify(redisson, never()).executeLuaScriptAsLongUseStringCodec(anyString(), anyList(), anyString());

        // 批刷：一次 Lua 带全部 msgId，FIFO 保序
        int removed = service.flushRemovalBatchOnce();
        assertEquals(3, removed);
        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(),
                eq("a"), eq("b"), eq("c"));
        verify(redisson, never()).executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(), anyString());

        // 空刷无事发生
        assertEquals(0, service.flushRemovalBatchOnce());
    }

    @Test
    void bufferOverflowMustDegradeToSyncSingleRemove() throws Exception {
        Field capField = C2CMsgRetryServiceImpl.class.getDeclaredField("REMOVAL_BUFFER_CAP");
        capField.setAccessible(true);
        int cap = capField.getInt(null);

        doAnswer(inv -> 1L).when(redisson)
                .executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(), anyString());

        for (int i = 0; i < cap; i++) {
            service.removeFromRetryQueue("m" + i);
        }
        verify(redisson, never()).executeLuaScriptAsLongUseStringCodec(anyString(), anyList(), anyString());

        // 第 cap+1 条触发同步降级（删除绝不能丢）
        service.removeFromRetryQueue("overflow-id");
        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(), eq("overflow-id"));
    }

    @Test
    void batchLuaFailureMustFallBackToPerIdSyncRemove() {
        doThrow(new RuntimeException("redis down")).when(redisson)
                .executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(), anyString(), anyString());
        doAnswer(inv -> 1L).when(redisson)
                .executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(), anyString());

        service.removeFromRetryQueue("x1");
        service.removeFromRetryQueue("x2");
        int removed = service.flushRemovalBatchOnce();

        assertEquals(0, removed);
        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(), eq("x1"));
        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(), eq("x2"));
    }

    @Test
    void shutdownMustDrainBuffer() {
        when(redisson.executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(),
                eq("s1"), eq("s2"))).thenReturn(2L);

        service.removeFromRetryQueue("s1");
        service.removeFromRetryQueue("s2");
        service.flushRemovalBufferOnShutdown();

        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(),
                eq("s1"), eq("s2"));
        assertEquals(0, service.flushRemovalBatchOnce());
    }
}
