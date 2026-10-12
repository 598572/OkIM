package com.xzll.connect.service.impl;

import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.lang.reflect.Field;
import java.util.concurrent.atomic.AtomicInteger;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;

/**
 * ch08 v13 单测：登记批量化（R09 保序）——推送回调必须在登记确认后执行；
 * 缓冲满/批量 Lua 失败降级同步登记后仍执行回调；停机排空。
 */
class C2CMsgRetryServiceImplBatchAddTest {

    private C2CMsgRetryServiceImpl service;
    private RedissonUtils redisson;
    private final String singleScript = "SINGLE";
    private final String batchScript = "BATCH";

    @BeforeEach
    void setUp() throws Exception {
        service = new C2CMsgRetryServiceImpl();
        redisson = mock(RedissonUtils.class);
        inject("redissonUtils", redisson);
        inject("addToRetryQueueScript", singleScript);
        inject("addToRetryQueueBatchScript", batchScript);
        inject("retryEnabled", true);
        // v21：本测试专测 Redis 批量登记/降级路径，显式脱离默认 memory 模式
        inject("retryStore", "redis");
        inject("retryDelays", new int[]{2, 30, 300});
        // §12.21 后推送回调经投递条带执行——测试内联执行以便断言
        com.xzll.connect.cluster.mq.DeliveryStripeExecutor stripe =
                org.mockito.Mockito.mock(com.xzll.connect.cluster.mq.DeliveryStripeExecutor.class);
        org.mockito.Mockito.doAnswer(inv -> {
            ((Runnable) inv.getArgument(1)).run();
            return null;
        }).when(stripe).executeByHash(org.mockito.ArgumentMatchers.anyInt(),
                org.mockito.ArgumentMatchers.any(Runnable.class));
        inject("deliveryStripeExecutor", stripe);
    }

    private void inject(String name, Object value) throws Exception {
        Field f = C2CMsgRetryServiceImpl.class.getDeclaredField(name);
        f.setAccessible(true);
        f.set(service, value);
    }

    private com.xzll.common.pojo.request.C2CSendMsgAO packet(String msgId) {
        com.xzll.common.pojo.request.C2CSendMsgAO ao = new com.xzll.common.pojo.request.C2CSendMsgAO();
        ao.setMsgId(msgId);
        ao.setClientMsgId("cmid-" + msgId);
        ao.setFromUserId("1");
        ao.setToUserId("2");
        ao.setMsgContent("hello");
        return ao;
    }

    @Test
    void pushCallbackMustRunOnlyAfterBatchRegisterConfirmed() {
        AtomicInteger pushes = new AtomicInteger();
        doAnswer(inv -> 1L).when(redisson)
                .executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(), any(), any(), any());

        service.addToRetryQueueBatched(packet("m1"), pushes::incrementAndGet);
        service.addToRetryQueueBatched(packet("m2"), pushes::incrementAndGet);
        // 入缓冲阶段：登记未确认，推送绝不能提前发生（R09）
        assertEquals(0, pushes.get());

        int added = service.flushAddBatchOnce();
        assertEquals(2, added);
        assertEquals(2, pushes.get());
        // 一次批量 Lua 承载全部三元组
        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(),
                any(), any(), any(), any(), any(), any());
    }

    @Test
    void bufferOverflowMustSyncRegisterThenPush() {
        Field capField;
        try {
            capField = C2CMsgRetryServiceImpl.class.getDeclaredField("ADD_BUFFER_CAP");
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
        capField.setAccessible(true);
        int cap;
        try {
            cap = capField.getInt(null);
        } catch (Exception e) {
            throw new RuntimeException(e);
        }

        AtomicInteger pushes = new AtomicInteger();
        doAnswer(inv -> 1L).when(redisson)
                .executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(), anyString(), anyString(), anyString());

        for (int i = 0; i < cap; i++) {
            service.addToRetryQueueBatched(packet("m" + i), null);
        }
        service.addToRetryQueueBatched(packet("overflow"), pushes::incrementAndGet);

        // 溢出条目走同步登记，且登记后立即推送
        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(),
                anyString(), anyString(), eq("overflow"));
        assertEquals(1, pushes.get());
    }

    @Test
    void batchLuaFailureMustFallBackToSyncPerEntryAndStillPush() {
        AtomicInteger pushes = new AtomicInteger();
        // 任意条数的批量调用都抛异常（varargs 通配）
        doThrow(new RuntimeException("redis down")).when(redisson)
                .executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(), any(Object[].class));
        doAnswer(inv -> 1L).when(redisson)
                .executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(), anyString(), anyString(), anyString());

        service.addToRetryQueueBatched(packet("x1"), pushes::incrementAndGet);
        service.addToRetryQueueBatched(packet("x2"), pushes::incrementAndGet);
        int added = service.flushAddBatchOnce();

        assertEquals(2, added);
        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(),
                anyString(), anyString(), eq("x1"));
        verify(redisson, times(1)).executeLuaScriptAsLongUseStringCodec(eq(singleScript), anyList(),
                anyString(), anyString(), eq("x2"));
        // 降级同步登记完成后，推送回调仍须执行
        assertEquals(2, pushes.get());
    }

    @Test
    void shutdownMustDrainAddBufferAndRunCallbacks() {
        AtomicInteger pushes = new AtomicInteger();
        doAnswer(inv -> 1L).when(redisson)
                .executeLuaScriptAsLongUseStringCodec(eq(batchScript), anyList(), any(), any(), any());

        service.addToRetryQueueBatched(packet("s1"), pushes::incrementAndGet);
        service.addToRetryQueueBatched(packet("s2"), pushes::incrementAndGet);
        service.flushRemovalBufferOnShutdown();

        assertTrue(pushes.get() >= 2);
        assertEquals(0, service.flushAddBatchOnce());
    }
}
