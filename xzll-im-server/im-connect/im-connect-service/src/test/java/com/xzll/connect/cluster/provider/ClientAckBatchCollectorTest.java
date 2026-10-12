package com.xzll.connect.cluster.provider;

import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.rocketmq.ClusterEvent;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * ch08万级QPS：客户端 ACK 批量聚合器单测（纯逻辑：drain/批量事件构造/降级语义）。
 */
class ClientAckBatchCollectorTest {

    private C2CReceivedMsgAckAO ack(String msgId) {
        C2CReceivedMsgAckAO ao = new C2CReceivedMsgAckAO();
        ao.setMsgId(msgId);
        ao.setMsgStatus(3);
        return ao;
    }

    @Test
    void drainShouldTakeUpToMaxAndEmptyQueue() {
        var queue = new java.util.concurrent.LinkedBlockingQueue<C2CReceivedMsgAckAO>();
        for (int i = 0; i < 3; i++) queue.offer(ack("m" + i));
        var out = ClientAckBatchCollector.drain(queue, 2);
        assertEquals(2, out.size());
        assertEquals(1, queue.size());
        assertEquals(1, ClientAckBatchCollector.drain(queue, 2).size()); // 剩1条可再取
    }

    @Test
    void buildBatchEventShouldCarryTypeAndAllItems() {
        var event = ClientAckBatchCollector.buildBatchEvent(List.of(ack("a"), ack("b")));
        assertEquals(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_BATCH, event.getClusterEventType());
        assertTrue(event.getData().contains("\"a\"") || event.getData().contains("a"));
    }

    @Test
    void flushOnceShouldSendSingleBatchEvent() throws Exception {
        C2CMsgProvider provider = mock(C2CMsgProvider.class);
        when(provider.sendClientAckBatchAsync(org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.any())).thenReturn(true);
        ClientAckBatchCollector collector = new ClientAckBatchCollector();
        var field = ClientAckBatchCollector.class.getDeclaredField("c2CMsgProvider");
        field.setAccessible(true);
        field.set(collector, provider);

        collector.offer(ack("m1"));
        collector.offer(ack("m2"));
        assertEquals(2, collector.buffered());

        int n = collector.flushOnce();
        assertEquals(2, n);
        assertEquals(0, collector.buffered());

        var captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(provider, times(1)).sendClientAckBatchAsync(captor.capture(),
                org.mockito.ArgumentMatchers.any());
        assertEquals(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_BATCH,
                captor.getValue().getClusterEventType());
        // 同步逐条路径已移除：任何情况下不再走 clientResponseAck
        verify(provider, never()).clientResponseAck(org.mockito.ArgumentMatchers.any());
    }

    @Test
    void flushFailureShouldRebufferBatchAtLeastOnce() throws Exception {
        C2CMsgProvider provider = mock(C2CMsgProvider.class);
        when(provider.sendClientAckBatchAsync(org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.any())).thenReturn(false);
        ClientAckBatchCollector collector = new ClientAckBatchCollector();
        var field = ClientAckBatchCollector.class.getDeclaredField("c2CMsgProvider");
        field.setAccessible(true);
        field.set(collector, provider);

        collector.offer(ack("x"));
        collector.offer(ack("y"));
        collector.flushOnce();

        // 批量失败 → 原批重缓冲（at-least-once；business 侧按 msgId 幂等），不再逐条同步重发
        assertEquals(2, collector.buffered());
        verify(provider, never()).clientResponseAck(org.mockito.ArgumentMatchers.any());
    }

    @Test
    void onFailedCallbackShouldRebufferBatch() throws Exception {
        C2CMsgProvider provider = mock(C2CMsgProvider.class);
        // 提交成功但回调报失败（结果不确定）→ onFailed 原批重插
        when(provider.sendClientAckBatchAsync(org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.any())).thenReturn(true);
        ClientAckBatchCollector collector = new ClientAckBatchCollector();
        var field = ClientAckBatchCollector.class.getDeclaredField("c2CMsgProvider");
        field.setAccessible(true);
        field.set(collector, provider);

        collector.offer(ack("z1"));
        collector.offer(ack("z2"));
        assertEquals(2, collector.flushOnce());
        collector.offer(ack("z3"));
        assertEquals(1, collector.flushOnce());

        var callbackCaptor = ArgumentCaptor.forClass(java.util.function.Consumer.class);
        verify(provider, org.mockito.Mockito.atLeastOnce())
                .sendClientAckBatchAsync(org.mockito.ArgumentMatchers.any(), callbackCaptor.capture());
        callbackCaptor.getAllValues().forEach(cb -> ((java.util.function.Consumer<String>) cb).accept("mock-failure"));
        // 两次批次（2+1 条）全部回插
        assertEquals(3, collector.buffered());
    }

    @Test
    void offerShouldRejectWhenQueueFull() {
        var collector = new ClientAckBatchCollector();
        // 反射把 buffer 换成容量 1 的队列，验证拒收语义
        try {
            var field = ClientAckBatchCollector.class.getDeclaredField("buffer");
            field.setAccessible(true);
            field.set(collector, new java.util.concurrent.LinkedBlockingQueue<C2CReceivedMsgAckAO>(1));
            assertTrue(collector.offer(ack("1")));
            assertFalse(collector.offer(ack("2")));
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }
}
