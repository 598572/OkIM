package com.xzll.connect.consumer;

import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.pojo.request.GroupReadReceiptPushAO;
import com.xzll.grpc.GroupMsgPush;
import com.xzll.grpc.ReadReceiptPush;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * fix-group-profile-at 批次C：GroupMsgBroadcastConsumer.buildGroupMsgPush
 * 断言下行 proto 补 at_user_ids(field 16)/at_all(17)，使接收端 SDK 能触发被@提醒。
 */
class GroupMsgBroadcastConsumerBuildPushTest {

    @Test
    void buildGroupMsgPush_setsAtUserIdsField16_andAtAll() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        GroupSendMsgAO packet = new GroupSendMsgAO();
        packet.setMsgId("123");
        packet.setFromUserId("1001");
        packet.setGroupId("9001");
        packet.setMsgFormat(1);
        packet.setMsgCreateTime(System.currentTimeMillis());
        packet.setAtUserIds(java.util.Arrays.asList("1002", "1003"));
        packet.setAtAll(true);

        GroupMsgPush push = consumer.buildGroupMsgPush(packet);

        assertEquals(2, push.getAtUserIdsCount());
        assertTrue(push.getAtUserIdsList().contains(1002L));
        assertTrue(push.getAtUserIdsList().contains(1003L));
        assertTrue(push.getAtAll());
    }

    @Test
    void buildGroupMsgPush_noAtUserIds_keepsFieldEmpty() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        GroupSendMsgAO packet = new GroupSendMsgAO();
        packet.setMsgId("124");
        packet.setFromUserId("1001");
        packet.setGroupId("9001");
        packet.setMsgFormat(1);
        packet.setMsgCreateTime(System.currentTimeMillis());

        GroupMsgPush push = consumer.buildGroupMsgPush(packet);

        assertEquals(0, push.getAtUserIdsCount());
        assertTrue(push.getAtUserIdsList().isEmpty());
    }

    @Test
    void buildGroupMsgPush_setsReplyInfoWhenPresent() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        GroupSendMsgAO packet = new GroupSendMsgAO();
        packet.setMsgId("125");
        packet.setFromUserId("1001");
        packet.setGroupId("9001");
        packet.setMsgFormat(1);
        packet.setMsgCreateTime(System.currentTimeMillis());
        packet.setReplyToMsgId("100");
        packet.setReplyToContent("原消息摘要");
        packet.setReplyToUserId("1002");
        packet.setReplyToNickname("张三");

        GroupMsgPush push = consumer.buildGroupMsgPush(packet);

        assertTrue(push.hasReplyInfo());
        assertEquals(100L, push.getReplyInfo().getReplyToMsgId());
        assertEquals("原消息摘要", push.getReplyInfo().getReplyToContent());
        assertEquals(1002L, push.getReplyInfo().getReplyToUserId());
        assertEquals("张三", push.getReplyInfo().getReplyToNickname());
    }

    @Test
    void buildGroupMsgPush_noReplyInfo_keepsFieldAbsent() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        GroupSendMsgAO packet = new GroupSendMsgAO();
        packet.setMsgId("126");
        packet.setFromUserId("1001");
        packet.setGroupId("9001");
        packet.setMsgFormat(1);
        packet.setMsgCreateTime(System.currentTimeMillis());

        GroupMsgPush push = consumer.buildGroupMsgPush(packet);

        assertTrue(!push.hasReplyInfo());
    }

    @Test
    void buildReadReceiptPush_setsGroupChatFields() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        GroupReadReceiptPushAO ao = new GroupReadReceiptPushAO()
            .setGroupId("9001")
            .setReaderUserId("1001")
            .setLastReadMsgId("123")
            .setSenderUserIds(List.of("1002"));

        ReadReceiptPush push = consumer.buildReadReceiptPush(ao);

        assertEquals(1001L, push.getFromUserId());
        assertEquals(9001L, push.getToUserId());
        assertEquals(123L, push.getLastReadMsgId());
        assertEquals(2, push.getChatType());
    }
}
