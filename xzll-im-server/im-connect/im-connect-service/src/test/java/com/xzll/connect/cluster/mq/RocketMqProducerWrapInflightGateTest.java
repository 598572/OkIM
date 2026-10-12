package com.xzll.connect.cluster.mq;

import com.xzll.common.rocketmq.ClusterEvent;
import org.apache.rocketmq.client.producer.DefaultMQProducer;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.lang.reflect.Field;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicInteger;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.mock;

/**
 * ch08 批E：MQ 异步在途闸单测——满时快速拒绝（不阻塞、不触发回调），
 * 终态回调（成功/失败）恰一次释放；同步异常也要释放。
 */
class RocketMqProducerWrapInflightGateTest {

    private RocketMqProducerWrap newWrapWithMockedProducer() throws Exception {
        RocketMqProducerWrap wrap = new RocketMqProducerWrap();
        DefaultMQProducer producer = mock(DefaultMQProducer.class);
        Field f = RocketMqProducerWrap.class.getDeclaredField("producerPool");
        f.setAccessible(true);
        f.set(wrap, java.util.List.of(producer));
        return wrap;
    }

    private ClusterEvent event() {
        ClusterEvent e = new ClusterEvent();
        e.setBalanceId("b1");
        return e;
    }

    @Test
    void gateRejectsImmediatelyWhenFullAndReleasesOnCallback() throws Exception {
        RocketMqProducerWrap wrap = newWrapWithMockedProducer();
        DefaultMQProducer producer = mock(DefaultMQProducer.class);
        Field f = RocketMqProducerWrap.class.getDeclaredField("producerPool");
        f.setAccessible(true);
        f.set(wrap, java.util.List.of(producer));

        // 捕获回调但不触发：模拟 broker 迟迟不响应（在途占满）
        List<org.apache.rocketmq.client.producer.SendCallback> cbs = new CopyOnWriteArrayList<>();
        doAnswer(inv -> {
            cbs.add(inv.getArgument(3));
            return null;
        }).when(producer).send(any(org.apache.rocketmq.common.message.Message.class),
                any(org.apache.rocketmq.client.producer.MessageQueueSelector.class),
                anyString(), any(org.apache.rocketmq.client.producer.SendCallback.class));

        // v11：闸容量改为系统属性可调（默认 1024），测试读取同一来源，避免写死数值
        int gateCap = Integer.getInteger("im.mq.maxInflightAsyncSends", 1024);
        java.util.function.Consumer<String> onFailed = r -> { };
        int accepted = 0;
        for (int i = 0; i < gateCap + 100; i++) {
            boolean ok = wrap.sendClusterEventAsync("T", event(), "b" + i, () -> { }, onFailed);
            if (ok) {
                accepted++;
            }
        }
        assertEquals(gateCap, accepted, "满后必须快速拒绝：接受的提交数应恰为闸容量");
        assertEquals(gateCap, cbs.size(), "拒绝的提交不得产生 producer 调用");

        // 终态回调后许可释放：先全部成功回调，再应能重新提交
        org.apache.rocketmq.client.producer.SendResult ok =
                new org.apache.rocketmq.client.producer.SendResult();
        ok.setSendStatus(org.apache.rocketmq.client.producer.SendStatus.SEND_OK);
        for (org.apache.rocketmq.client.producer.SendCallback cb : cbs) {
            cb.onSuccess(ok);
        }
        assertTrue(wrap.sendClusterEventAsync("T", event(), "bx", () -> { }, onFailed),
                "回调释放后应可继续提交");
    }

    @Test
    void synchronousExceptionReleasesPermit() throws Exception {
        RocketMqProducerWrap wrap = newWrapWithMockedProducer();
        DefaultMQProducer producer = mock(DefaultMQProducer.class);
        Field f = RocketMqProducerWrap.class.getDeclaredField("producerPool");
        f.setAccessible(true);
        f.set(wrap, java.util.List.of(producer));
        AtomicInteger calls = new AtomicInteger();
        doAnswer(inv -> {
            if (calls.incrementAndGet() == 1) {
                throw new IllegalStateException("simulated submit failure");
            }
            return null;
        }).when(producer).send(any(org.apache.rocketmq.common.message.Message.class),
                any(org.apache.rocketmq.client.producer.MessageQueueSelector.class),
                anyString(), any(org.apache.rocketmq.client.producer.SendCallback.class));

        assertFalse(wrap.sendClusterEventAsync("T", event(), "b1", () -> { }, r -> { }),
                "同步异常应返回 false");
        assertTrue(wrap.sendClusterEventAsync("T", event(), "b2", () -> { }, r -> { }),
                "同步异常释放占位后，下次提交应被接受");
    }
}
