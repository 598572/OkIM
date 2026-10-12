package com.xzll.business.handler;

import cn.hutool.json.JSONUtil;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mongo.ImGroupMemberReadWatermark;
import com.xzll.business.service.ImGroupMsgReadWatermarkService;
import com.xzll.business.service.ImGroupMsgRecordService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupReadReceiptPushAO;
import com.xzll.common.rocketmq.ClusterEvent;
import org.junit.jupiter.api.Test;

import java.util.ArrayList;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * feat-group-read-count A1：群已读事件 → 水位线 upsert + 覆盖作者推送事件。
 * 纯 JUnit + 手写假实现（不依赖 Mockito，避免本机 ByteBuddy attach 限制）。
 */
class GroupMsgReadStatusHandlerTest {

    private final FakeWatermarkService watermark = new FakeWatermarkService();
    private final FakeMsgRecordService msgRecord = new FakeMsgRecordService();
    private final FakeProducer producer = new FakeProducer();
    private final GroupMsgReadStatusHandler handler =
            new GroupMsgReadStatusHandler(watermark, msgRecord, producer);

    @Test
    void handleReadStatus_upsertsWatermarkWithGroupIdUserAndMsgId() {
        msgRecord.coveredSenders = List.of("u2");
        handler.handleReadStatus("g1", "u1", 100L);
        assertEquals(1, watermark.upserts.size());
        assertEquals("g1", watermark.upserts.get(0).groupId);
        assertEquals("u1", watermark.upserts.get(0).userId);
        assertEquals(100L, watermark.upserts.get(0).lastReadMsgId);
    }

    @Test
    void handleReadStatus_nonexistentMsgId_rejectsWatermark() {
        // 走查12项#8：本地系统提示的雪花 id 在服务端不存在 → 拒绝写入水位线
        msgRecord.messageByMsgId = null;
        handler.handleReadStatus("g1", "u1", 2108379353525129221L);
        assertTrue(watermark.upserts.isEmpty());
        assertTrue(producer.events.isEmpty());
    }

    @Test
    void handleReadStatus_systemMsgAnchor_rejectsWatermark() {
        // 走查12项#8：锚点为系统消息(msgFormat=9)同样拒绝——系统提示无已读概念
        msgRecord.messageByMsgId = systemMessage();
        handler.handleReadStatus("g1", "u1", 100L);
        assertTrue(watermark.upserts.isEmpty());
        assertTrue(producer.events.isEmpty());
    }

    @Test
    void handleReadStatus_sendsPushEventWithCoveredSenders() {
        msgRecord.coveredSenders = List.of("u2", "u3");

        handler.handleReadStatus("g1", "u1", 100L);

        assertEquals(1, producer.events.size());
        ClusterEvent event = producer.events.get(0);
        assertEquals(ImConstant.ClusterEventTypeConstant.GROUP_READ_RECEIPT_PUSH,
                event.getClusterEventType());
        GroupReadReceiptPushAO ao = JSONUtil.toBean(event.getData(), GroupReadReceiptPushAO.class);
        assertEquals("g1", ao.getGroupId());
        assertEquals("u1", ao.getReaderUserId());
        assertEquals("100", ao.getLastReadMsgId());
        assertEquals(List.of("u2", "u3"), ao.getSenderUserIds());
    }

    @Test
    void handleReadStatus_noSenders_skipsPushEvent() {
        msgRecord.coveredSenders = List.of();
        handler.handleReadStatus("g1", "u1", 100L);
        assertEquals(1, watermark.upserts.size());
        assertTrue(producer.events.isEmpty());
    }

    @Test
    void handleReadStatus_sendersExceedCap_skipsPushEvent() {
        List<String> manySenders = new ArrayList<>();
        for (int i = 0; i < 101; i++) {
            manySenders.add("u" + i);
        }
        msgRecord.coveredSenders = manySenders;
        handler.handleReadStatus("g1", "u1", 100L);
        assertEquals(1, watermark.upserts.size());
        assertTrue(producer.events.isEmpty());
    }

    // ==================== 测试假实现 ====================

    private static com.xzll.business.entity.mongo.ImGroupMsgRecordMongo realMessage() {
        com.xzll.business.entity.mongo.ImGroupMsgRecordMongo m =
                new com.xzll.business.entity.mongo.ImGroupMsgRecordMongo();
        m.setMsgFormat(1);
        return m;
    }

    private static com.xzll.business.entity.mongo.ImGroupMsgRecordMongo systemMessage() {
        com.xzll.business.entity.mongo.ImGroupMsgRecordMongo m =
                new com.xzll.business.entity.mongo.ImGroupMsgRecordMongo();
        m.setMsgFormat(9);
        return m;
    }

    static class WatermarkCall {
        final String groupId;
        final String userId;
        final long lastReadMsgId;

        WatermarkCall(String groupId, String userId, long lastReadMsgId) {
            this.groupId = groupId;
            this.userId = userId;
            this.lastReadMsgId = lastReadMsgId;
        }
    }

    static class FakeWatermarkService implements ImGroupMsgReadWatermarkService {
        final List<WatermarkCall> upserts = new ArrayList<>();

        @Override
        public void upsertWatermark(String groupId, String userId, long lastReadMsgId) {
            upserts.add(new WatermarkCall(groupId, userId, lastReadMsgId));
        }

        @Override
        public long countReadByMsgId(String groupId, long msgId, String excludeUserId) {
            return 0;
        }

        @Override
        public List<String> findReadUserIds(String groupId, long msgId, String excludeUserId) {
            return List.of();
        }

        @Override
        public List<ImGroupMemberReadWatermark> findByGroupId(String groupId) {
            return List.of();
        }

        @Override
        public long countReadFromWatermarks(
                List<ImGroupMemberReadWatermark> watermarks, long msgId, String excludeUserId) {
            return 0;
        }

        @Override
        public void removeMemberWatermark(String groupId, String userId) {
        }

        @Override
        public void removeGroupWatermarks(String groupId) {
        }
    }

    static class FakeMsgRecordService implements ImGroupMsgRecordService {
        List<String> coveredSenders = List.of();

        /** 走查12项#8：水位线锚点校验用——默认返回真实消息（msgFormat=1） */
        com.xzll.business.entity.mongo.ImGroupMsgRecordMongo messageByMsgId =
                realMessage();

        @Override
        public com.xzll.business.entity.mongo.ImGroupMsgRecordMongo getGroupMessageByMsgId(
                String chatId, String msgId) {
            return messageByMsgId;
        }

        @Override
        public List<String> findCoveredSenders(String groupId, long lastReadMsgId, String excludeUserId) {
            return coveredSenders;
        }

        @Override
        public com.xzll.business.service.C2CSaveResult saveGroupMsg(com.xzll.common.pojo.request.GroupSendMsgAO dto) {
            return com.xzll.business.service.C2CSaveResult.INSERTED;
        }

        @Override
        public boolean updateGroupMsgAckStatus(com.xzll.common.pojo.request.GroupAckMsgAO ackMsgAO) {
            return false;
        }

        @Override
        public boolean updateGroupMsgWithdrawStatus(com.xzll.common.pojo.request.GroupWithdrawMsgAO withdrawMsgAO) {
            return false;
        }

        @Override
        public java.util.Map<String, com.xzll.business.entity.mongo.ImGroupMsgRecordMongo> batchGetLastMessages(
                java.util.Map<String, String> chatMsgIds) {
            return java.util.Map.of();
        }

        @Override
        public java.util.Map<String, com.xzll.business.entity.mongo.ImGroupMsgRecordMongo> batchGetLastMessagesByChatIds(
                List<String> chatIds) {
            return java.util.Map.of();
        }

        @Override
        public java.util.Map<String, Object> queryGroupChatHistory(
                String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse) {
            return java.util.Map.of();
        }

        @Override
        public java.util.Map<String, Object> queryGroupReadCountMessages(
                String chatId, String fromMsgId, String toMsgId, int limit) {
            return java.util.Map.of("messages", java.util.List.of(), "hasMore", false);
        }
    }

    static class FakeProducer extends RocketMqProducerWrap {
        final List<ClusterEvent> events = new ArrayList<>();

        @Override
        public boolean sendClusterEvent(String topic, ClusterEvent event, String balanceId) {
            events.add(event);
            return true;
        }
    }
}
