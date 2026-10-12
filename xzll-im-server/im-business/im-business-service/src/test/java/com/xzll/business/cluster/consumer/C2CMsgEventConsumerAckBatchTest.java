package com.xzll.business.cluster.consumer;

import com.xzll.business.handler.c2c.C2CClientReceivedAckMsgHandler;
import com.xzll.business.metrics.C2CConsumeMetrics;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.rocketmq.ClusterEvent;
import cn.hutool.json.JSONUtil;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;

/**
 * ch08万级QPS：connect 侧 ACK 批量事件（C2C_CLIENT_RECEIVED_ACK_BATCH）消费分发单测。
 * 语义：批量事件按序逐条复用既有 clientReceivedAckMsgDeal 处理；空批/坏类型安全。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class C2CMsgEventConsumerAckBatchTest {

    @Mock
    private C2CClientReceivedAckMsgHandler ackHandler;

    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;

    private C2CMsgEventConsumer consumer;

    @BeforeEach
    void setUp() throws Exception {
        consumer = new C2CMsgEventConsumer();
        ReflectionTestUtils.setField(consumer, "c2CClientReceivedAckMsgHandler", ackHandler);
        ReflectionTestUtils.setField(consumer, "c2CConsumeMetrics", mock(C2CConsumeMetrics.class));
        ReflectionTestUtils.setField(consumer, "rocketMqProducerWrap", rocketMqProducerWrap);
        // 测试期内不真正触发延迟修复任务
        C2CMsgEventConsumer.ackRepairDelaySeconds = 3600;
    }

    private ClusterEvent batchEvent(List<C2CReceivedMsgAckAO> batch) {
        ClusterEvent event = new ClusterEvent();
        event.setData(JSONUtil.toJsonStr(batch));
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_BATCH);
        return event;
    }

    private C2CReceivedMsgAckAO ack(String msgId) {
        C2CReceivedMsgAckAO ao = new C2CReceivedMsgAckAO();
        ao.setMsgId(msgId);
        ao.setMsgStatus(3);
        return ao;
    }

    @Test
    void batchEventShouldDispatchEachAckToHandler() {
        consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC,
                batchEvent(List.of(ack("100"), ack("101"), ack("102"))));
        verify(ackHandler, times(3)).clientReceivedAckMsgDeal(any(C2CReceivedMsgAckAO.class));
    }

    @Test
    void emptyBatchShouldNotTouchHandler() {
        consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, batchEvent(List.of()));
        verify(ackHandler, times(0)).clientReceivedAckMsgDeal(any(C2CReceivedMsgAckAO.class));
    }

    @Test
    void jsonRoundTripShouldPreserveChatIdAndFields() {
        C2CReceivedMsgAckAO ao = ack("300");
        ao.setChatId("cht_300_x");
        ao.setFromUserId("151394745349");
        ao.setToUserId("151394745348");
        ao.setClientMsgId("cmid-1");
        ao.setMsgIds(java.util.List.of("300"));
        String json = cn.hutool.json.JSONUtil.toJsonStr(java.util.List.of(ao));
        System.out.println("[ROUNDTRIP] json=" + json);
        List<C2CReceivedMsgAckAO> back = cn.hutool.json.JSONUtil.toList(json, C2CReceivedMsgAckAO.class);
        org.junit.jupiter.api.Assertions.assertNotNull(back);
        org.junit.jupiter.api.Assertions.assertEquals(1, back.size());
        C2CReceivedMsgAckAO item = back.get(0);
        org.junit.jupiter.api.Assertions.assertEquals("cht_300_x", item.getChatId(), "chatId 必须在批量序列化往返后保留");
        org.junit.jupiter.api.Assertions.assertEquals("300", item.getMsgId());
        org.junit.jupiter.api.Assertions.assertEquals("151394745349", item.getFromUserId());
    }

    @Test
    void notInsertedItemShouldBeRepublishedWithMsgIdKey() {
        // ch08压力：首次 miss 改走本机延迟修复（MQ 零回灌），仅打 repairCount 标记并挂起本机任务
        C2CReceivedMsgAckAO bad = ack("900");
        org.mockito.Mockito.doThrow(new com.xzll.business.exception.MsgNotInsertedException("not inserted"))
                .when(ackHandler).clientReceivedAckMsgDeal(org.mockito.ArgumentMatchers.argThat(a -> a != null && "900".equals(a.getMsgId())));
        int pendingBefore = C2CMsgEventConsumer.ackRepairPending();
        consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, batchEvent(List.of(bad, ack("901"))));

        verify(ackHandler, times(2)).clientReceivedAckMsgDeal(any(C2CReceivedMsgAckAO.class));
        // 消费者改写的是反序列化副本，从 handler 捕获的引用上断言
        var captor = org.mockito.ArgumentCaptor.forClass(C2CReceivedMsgAckAO.class);
        verify(ackHandler, org.mockito.Mockito.atLeastOnce()).clientReceivedAckMsgDeal(captor.capture());
        C2CReceivedMsgAckAO handled = captor.getAllValues().stream()
                .filter(a -> "900".equals(a.getMsgId())).findFirst().orElseThrow();
        org.junit.jupiter.api.Assertions.assertEquals(java.lang.Integer.valueOf(1), handled.getRepairCount(),
                "首 miss 的 ack 副本必须打上 repairCount=1 标记");
        org.junit.jupiter.api.Assertions.assertEquals(pendingBefore + 1, C2CMsgEventConsumer.ackRepairPending(),
                "应挂起 1 个本机修复任务");
        verify(rocketMqProducerWrap, times(0)).sendClusterEvent(
                org.mockito.ArgumentMatchers.anyString(), any(com.xzll.common.rocketmq.ClusterEvent.class), org.mockito.ArgumentMatchers.anyString());
        verify(rocketMqProducerWrap, times(0)).sendDelayClusterEvent(
                org.mockito.ArgumentMatchers.anyString(), any(com.xzll.common.rocketmq.ClusterEvent.class),
                org.mockito.ArgumentMatchers.anyString(), org.mockito.ArgumentMatchers.anyInt());
    }

    @Test
    void republishedAckShouldCarryRepairCountOne() {
        // ch08压力：首次 miss 不回灌 MQ——本机延迟修复 + repairCount 标记（孤儿判定依据）
        C2CReceivedMsgAckAO bad = ack("910");
        org.mockito.Mockito.doThrow(new com.xzll.business.exception.MsgNotInsertedException("not inserted"))
                .when(ackHandler).clientReceivedAckMsgDeal(org.mockito.ArgumentMatchers.argThat(a -> a != null && "910".equals(a.getMsgId())));
        consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, batchEvent(List.of(bad)));

        var captor = org.mockito.ArgumentCaptor.forClass(C2CReceivedMsgAckAO.class);
        verify(ackHandler, org.mockito.Mockito.atLeastOnce()).clientReceivedAckMsgDeal(captor.capture());
        C2CReceivedMsgAckAO handled = captor.getAllValues().stream()
                .filter(a -> "910".equals(a.getMsgId())).findFirst().orElseThrow();
        org.junit.jupiter.api.Assertions.assertEquals(java.lang.Integer.valueOf(1), handled.getRepairCount(),
                "修复的 ack 必须携带 repairCount=1");
        verify(rocketMqProducerWrap, times(0)).sendClusterEvent(
                org.mockito.ArgumentMatchers.anyString(), any(com.xzll.common.rocketmq.ClusterEvent.class), org.mockito.ArgumentMatchers.anyString());
        verify(rocketMqProducerWrap, times(0)).sendDelayClusterEvent(
                org.mockito.ArgumentMatchers.anyString(), any(com.xzll.common.rocketmq.ClusterEvent.class),
                org.mockito.ArgumentMatchers.anyString(), org.mockito.ArgumentMatchers.anyInt());
    }

    @Test
    void orphanAckWithRepairCountShouldBeDroppedWithoutRepublish() {
        // ch08压力：已修复过 1 次仍 miss = 孤儿 ack，必须丢弃且不再重发/不再挂起本机任务
        C2CReceivedMsgAckAO orphan = ack("920");
        orphan.setRepairCount(1);
        org.mockito.Mockito.doThrow(new com.xzll.business.exception.MsgNotInsertedException("still missing"))
                .when(ackHandler).clientReceivedAckMsgDeal(org.mockito.ArgumentMatchers.argThat(a -> a != null && "920".equals(a.getMsgId())));
        int pendingBefore = C2CMsgEventConsumer.ackRepairPending();
        org.junit.jupiter.api.Assertions.assertDoesNotThrow(
                () -> consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, batchEvent(List.of(orphan))));
        org.junit.jupiter.api.Assertions.assertEquals(pendingBefore, C2CMsgEventConsumer.ackRepairPending(),
                "孤儿不得再挂起修复任务");
        verify(rocketMqProducerWrap, times(0)).sendClusterEvent(
                org.mockito.ArgumentMatchers.anyString(), any(com.xzll.common.rocketmq.ClusterEvent.class), org.mockito.ArgumentMatchers.anyString());
        verify(rocketMqProducerWrap, times(0)).sendDelayClusterEvent(
                org.mockito.ArgumentMatchers.anyString(), any(com.xzll.common.rocketmq.ClusterEvent.class),
                org.mockito.ArgumentMatchers.anyString(), org.mockito.ArgumentMatchers.anyInt());
    }

    @Test
    void singleOrphanAckMissShouldBeSwallowed() {
        // ch08压力：单条修复重发（repairCount=1）仍 miss → 吞掉异常丢弃，不再进 RECONSUME_LATER
        ClusterEvent event = new ClusterEvent();
        C2CReceivedMsgAckAO orphan = ack("930");
        orphan.setRepairCount(1);
        event.setData(JSONUtil.toJsonStr(orphan));
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_MSG);
        org.mockito.Mockito.doThrow(new com.xzll.business.exception.MsgNotInsertedException("still missing"))
                .when(ackHandler).clientReceivedAckMsgDeal(org.mockito.ArgumentMatchers.argThat(a -> a != null && "930".equals(a.getMsgId())));
        org.junit.jupiter.api.Assertions.assertDoesNotThrow(
                () -> consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, event));
        verify(rocketMqProducerWrap, times(0)).sendClusterEvent(
                org.mockito.ArgumentMatchers.anyString(), any(com.xzll.common.rocketmq.ClusterEvent.class), org.mockito.ArgumentMatchers.anyString());
    }

    @Test
    void singlePlainAckMissShouldStillRethrow() {
        // 无预算标签的单条 miss 维持原语义：异常上抛（消费包装器转 RECONSUME_LATER 兜底）
        ClusterEvent event = new ClusterEvent();
        event.setData(JSONUtil.toJsonStr(ack("940")));
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_MSG);
        org.mockito.Mockito.doThrow(new com.xzll.business.exception.MsgNotInsertedException("not inserted"))
                .when(ackHandler).clientReceivedAckMsgDeal(org.mockito.ArgumentMatchers.argThat(a -> a != null && "940".equals(a.getMsgId())));
        org.junit.jupiter.api.Assertions.assertThrows(com.xzll.business.exception.MsgNotInsertedException.class,
                () -> consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, event));
    }

    @Test
    void deterministicFailureShouldSkipWithoutRepublish() {
        C2CReceivedMsgAckAO bad = ack("902");
        org.mockito.Mockito.doThrow(new com.xzll.business.exception.MsgPersistFailedException("guard"))
                .when(ackHandler).clientReceivedAckMsgDeal(org.mockito.ArgumentMatchers.argThat(a -> a != null && "902".equals(a.getMsgId())));
        consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, batchEvent(List.of(bad)));
        verify(rocketMqProducerWrap, times(0)).sendClusterEvent(
                org.mockito.ArgumentMatchers.anyString(), any(com.xzll.common.rocketmq.ClusterEvent.class), org.mockito.ArgumentMatchers.anyString());
    }

    @Test
    void singleAckEventStillSupported() {
        ClusterEvent event = new ClusterEvent();
        event.setData(JSONUtil.toJsonStr(ack("200")));
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_MSG);
        consumer.handleEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, event);
        verify(ackHandler, times(1)).clientReceivedAckMsgDeal(any(C2CReceivedMsgAckAO.class));
    }
}
