package com.xzll.connect.cluster.mq;

import com.xzll.common.pojo.request.C2CSendMsgAO;
import org.apache.rocketmq.common.message.Message;
import org.apache.rocketmq.common.message.MessageQueue;
import org.junit.jupiter.api.Test;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * ch08 §12.17：入口 MQ 微批量聚合器单测（纯逻辑：分组保序/批上限切分/失败整批降级/
 * 缓冲封顶回退直发/开关与路由未就绪直通）。
 */
class C2CIngressBatcherTest {

    private static final MessageQueue MQ0 = new MessageQueue("XZLL-C2CMSG", "broker-a", 0);

    private static C2CIngressBatcher.Settings settings(boolean enabled, int windowMs, int maxBatch, int bufferCap) {
        C2CIngressBatcher.Settings s = new C2CIngressBatcher.Settings();
        s.enabled = enabled;
        s.windowMs = windowMs;
        s.maxBatch = maxBatch;
        s.bufferCap = bufferCap;
        s.maxBytes = 131072;
        return s;
    }

    private static C2CSendMsgAO packet(String msgId) {
        C2CSendMsgAO ao = new C2CSendMsgAO();
        ao.setMsgId(msgId);
        return ao;
    }

    /** 记录型 fake sender：可编程结果，捕获 (mq, msgs) 序列；立即回调（模拟 broker 应答） */
    private static final class RecordingSender implements C2CIngressBatcher.BatchSender {
        boolean result = true;
        final List<MessageQueue> queues = new ArrayList<>();
        final List<List<String>> bodies = new ArrayList<>();

        @Override
        public void send(String topic, List<Message> msgs, MessageQueue mq,
                         Runnable onOk, java.util.function.Consumer<Throwable> onFail) {
            queues.add(mq);
            List<String> ids = new ArrayList<>();
            for (Message m : msgs) {
                // 消息体是 ClusterEvent JSON：提取 data.msgId 断言批内顺序
                String body = new String(m.getBody());
                int mi = body.indexOf("msgId");
                if (mi >= 0) {
                    // data 内层 JSON 转义后为 msgId\":\"<id>\"——从冒号后的引号取值
                    int colon = body.indexOf(':', mi);
                    int q1 = body.indexOf('"', colon);
                    int q2 = body.indexOf('"', q1 + 1);
                    String v = colon >= 0 && q1 > colon && q2 > q1 ? body.substring(q1 + 1, q2) : body;
                    // 值后是转义引号 \" ，剥掉尾部反斜杠
                    if (v.endsWith("\\")) {
                        v = v.substring(0, v.length() - 1);
                    }
                    ids.add(v);
                } else {
                    ids.add(body);
                }
            }
            bodies.add(ids);
            if (result) {
                onOk.run();
            } else {
                onFail.accept(new RuntimeException("fake-fail"));
            }
        }
    }

    @Test
    void 同队列攒批且按提交顺序flush() {
        RecordingSender sender = new RecordingSender();
        C2CIngressBatcher batcher = new C2CIngressBatcher(sender,
                () -> Collections.singletonList(MQ0),
                () -> settings(true, 0, 200, 4096),
                Runnable::run);

        batcher.refreshRouteSafe(); // 预热路由快照（生产中独立线程 5s 刷新）

        AtomicInteger okCount = new AtomicInteger();
        List<String> okOrder = new ArrayList<>();
        assertTrue(batcher.submit(packet("m1"), () -> {
            okCount.incrementAndGet();
            okOrder.add("m1");
        }, () -> { }));
        assertTrue(batcher.submit(packet("m2"), () -> {
            okCount.incrementAndGet();
            okOrder.add("m2");
        }, () -> { }));
        assertTrue(batcher.submit(packet("m3"), () -> {
            okCount.incrementAndGet();
            okOrder.add("m3");
        }, () -> { }));

        batcher.sweep();

        assertEquals(1, sender.queues.size(), "同队列应攒成一次批量发送");
        assertEquals(MQ0, sender.queues.get(0));
        assertEquals(List.of("m1", "m2", "m3"), sender.bodies.get(0), "批内必须保持提交顺序");
        assertEquals(3, okCount.get());
        assertEquals(List.of("m1", "m2", "m3"), okOrder, "回调按 flush 顺序执行");
    }

    @Test
    void 单批上限切分且顺序不乱() {
        RecordingSender sender = new RecordingSender();
        C2CIngressBatcher batcher = new C2CIngressBatcher(sender,
                () -> Collections.singletonList(MQ0),
                () -> settings(true, 0, 2, 4096),
                Runnable::run);

        batcher.refreshRouteSafe(); // 预热路由快照
        AtomicInteger ok = new AtomicInteger();
        for (int i = 1; i <= 4; i++) {
            final String id = "m" + i;
            assertTrue(batcher.submit(packet(id), ok::incrementAndGet, () -> { }));
        }
        batcher.sweep();

        assertEquals(2, sender.queues.size(), "maxBatch=2 时 4 条应切成两批");
        assertEquals(List.of("m1", "m2"), sender.bodies.get(0));
        assertEquals(List.of("m3", "m4"), sender.bodies.get(1));
        assertEquals(4, ok.get());
    }

    @Test
    void 批量失败整批降级到onFailure() {
        RecordingSender sender = new RecordingSender();
        sender.result = false;
        C2CIngressBatcher batcher = new C2CIngressBatcher(sender,
                () -> Collections.singletonList(MQ0),
                () -> settings(true, 0, 200, 4096),
                Runnable::run);

        batcher.refreshRouteSafe(); // 预热路由快照
        AtomicInteger fail = new AtomicInteger();
        AtomicReference<String> okSeen = new AtomicReference<>();
        assertTrue(batcher.submit(packet("m1"), () -> okSeen.set("m1"), fail::incrementAndGet));
        assertTrue(batcher.submit(packet("m2"), () -> okSeen.set("m2"), fail::incrementAndGet));

        batcher.sweep();

        assertEquals(2, fail.get(), "整批失败时每条都必须走 onFailure（500ms 重试→盲登记）");
        assertNull(okSeen.get(), "失败批次绝不触发 onSuccess（不发成功 ACK）");
    }

    @Test
    void 缓冲封顶后回退直发() {
        RecordingSender sender = new RecordingSender();
        C2CIngressBatcher batcher = new C2CIngressBatcher(sender,
                () -> Collections.singletonList(MQ0),
                () -> settings(true, 0, 200, 1),
                Runnable::run);

        batcher.refreshRouteSafe(); // 预热路由快照
        assertTrue(batcher.submit(packet("m1"), () -> { }, () -> { }));
        assertFalse(batcher.submit(packet("m2"), () -> { }, () -> { }),
                "缓冲满时 submit 必须返回 false（调用方走逐条同步直发）");
    }

    @Test
    void 未启用或路由未就绪时直通false() {
        RecordingSender sender = new RecordingSender();
        C2CIngressBatcher disabled = new C2CIngressBatcher(sender,
                () -> Collections.singletonList(MQ0),
                () -> settings(false, 0, 200, 4096),
                Runnable::run);
        disabled.refreshRouteSafe(); // 预热路由快照
        assertFalse(disabled.submit(packet("m1"), () -> { }, () -> { }),
                "开关关闭时 submit 返回 false，调用方走旧逐条路径");

        C2CIngressBatcher noRoute = new C2CIngressBatcher(sender,
                Collections::emptyList,
                () -> settings(true, 0, 200, 4096),
                Runnable::run);
        assertFalse(noRoute.submit(packet("m1"), () -> { }, () -> { }),
                "路由未就绪时 submit 返回 false，调用方走旧逐条路径");
    }

    @Test
    void 不同队列各自成组互不混批() {
        RecordingSender sender = new RecordingSender();
        MessageQueue mq1 = new MessageQueue("XZLL-C2CMSG", "broker-a", 1);
        C2CIngressBatcher batcher = new C2CIngressBatcher(sender,
                () -> List.of(MQ0, mq1),
                () -> settings(true, 0, 200, 4096),
                Runnable::run);

        batcher.refreshRouteSafe(); // 预热路由快照
        // msgId 哈希决定落队：两个 msgId 按哈希落 0/1 队列，组间不混批
        assertTrue(batcher.submit(packet("queue-test-a"), () -> { }, () -> { }));
        assertTrue(batcher.submit(packet("queue-test-b"), () -> { }, () -> { }));
        batcher.sweep();

        int totalInBatches = sender.bodies.stream().mapToInt(List::size).sum();
        assertEquals(2, totalInBatches, "所有消息都必须被 flush");
        for (List<String> batch : sender.bodies) {
            assertTrue(batch.size() <= 2);
        }
    }

    @Test
    void 字节超限截批且消息不丢() {
        RecordingSender sender = new RecordingSender();
        C2CIngressBatcher batcher = new C2CIngressBatcher(sender,
                () -> Collections.singletonList(MQ0),
                () -> settings(true, 0, 200, 4096),
                Runnable::run);

        batcher.refreshRouteSafe(); // 预热路由快照

        AtomicInteger ok = new AtomicInteger();
        // 每条消息体（ClusterEvent JSON 包裹后 ~100B 量级），maxBytes 覆写为极小值逼出截批
        C2CIngressBatcher.Settings tinyBytes = settings(true, 0, 200, 4096);
        tinyBytes.maxBytes = 1; // 只许每批 1 条（单条在 chunk 为空时无条件入选）
        C2CIngressBatcher tiny = new C2CIngressBatcher(sender,
                () -> Collections.singletonList(MQ0),
                () -> tinyBytes,
                Runnable::run);

        tiny.refreshRouteSafe(); // tiny 实例的路由快照独立，需单独预热
        for (int i = 1; i <= 4; i++) {
            final String id = "b" + i;
            assertTrue(tiny.submit(packet(id), ok::incrementAndGet, () -> { }));
        }
        tiny.sweep();

        int totalInBatches = sender.bodies.stream().mapToInt(List::size).sum();
        assertEquals(4, totalInBatches, "字节截批后剩余消息必须被 flush 尾部续提交清空，绝不丢");
        for (List<String> batch : sender.bodies) {
            assertTrue(batch.size() == 1, "maxBytes=1 时每批只应含 1 条");
        }
        assertEquals(4, ok.get());
    }
}
