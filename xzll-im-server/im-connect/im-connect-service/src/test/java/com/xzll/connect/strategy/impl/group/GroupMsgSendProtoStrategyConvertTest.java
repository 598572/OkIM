package com.xzll.connect.strategy.impl.group;

import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.grpc.GroupSendReq;
import com.xzll.grpc.ReplyInfo;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;

/**
 * fix-group-profile-at 批次C：GroupMsgSendProtoStrategyImpl.convertToAO
 * 断言上行 proto at_user_ids(field 11)/at_all(12) 结构化透传到 AO（不再依赖内容正则）。
 */
class GroupMsgSendProtoStrategyConvertTest {

    @Test
    void convertToAO_propagatesAtUserIds_andAtAll() {
        GroupMsgSendProtoStrategyImpl strategy = new GroupMsgSendProtoStrategyImpl();

        long atUser = 1002L;
        GroupSendReq req = GroupSendReq.newBuilder()
                .setMsgId(999L)
                .setFrom(1001L)
                .setGroupId(9001L)
                .addAtUserIds(atUser)
                .setAtAll(false)
                .build();

        GroupSendMsgAO ao = strategy.convertToAO(req);

        assertNotNull(ao.getAtUserIds());
        assertEquals(1, ao.getAtUserIds().size());
        assertEquals(String.valueOf(atUser), ao.getAtUserIds().get(0));
        assertFalse(ao.getAtAll());
    }

    @Test
    void convertToAO_propagatesReplyInfo() {
        GroupMsgSendProtoStrategyImpl strategy = new GroupMsgSendProtoStrategyImpl();

        ReplyInfo reply = ReplyInfo.newBuilder()
                .setReplyToMsgId(100L)
                .setReplyToContent("原消息摘要")
                .setReplyToUserId(1002L)
                .setReplyToNickname("张三")
                .build();
        GroupSendReq req = GroupSendReq.newBuilder()
                .setMsgId(999L)
                .setFrom(1001L)
                .setGroupId(9001L)
                .setReplyInfo(reply)
                .build();

        GroupSendMsgAO ao = strategy.convertToAO(req);

        assertEquals("100", ao.getReplyToMsgId());
        assertEquals("原消息摘要", ao.getReplyToContent());
        assertEquals("1002", ao.getReplyToUserId());
        assertEquals("张三", ao.getReplyToNickname());
    }
}
