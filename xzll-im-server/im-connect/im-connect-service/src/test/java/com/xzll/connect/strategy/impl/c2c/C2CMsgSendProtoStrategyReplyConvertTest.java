package com.xzll.connect.strategy.impl.c2c;

import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.grpc.C2CSendReq;
import com.xzll.grpc.ReplyInfo;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * fix-chat-write-feedback §3 回复引用：C2CMsgSendProtoStrategyImpl
 * 上行 reply_info(field 10) 透传断言。
 *
 * - convertToAO：C2CSendReq.replyInfo → AO.replyTo* 字段
 * - buildPushMsgResp：AO.replyTo* 字段 → C2CMsgPush.replyInfo（下行给接收端）
 */
class C2CMsgSendProtoStrategyReplyConvertTest {

    @Test
    void convertToAO_propagatesReplyInfo() {
        C2CMsgSendProtoStrategyImpl strategy = new C2CMsgSendProtoStrategyImpl();

        ReplyInfo replyInfo = ReplyInfo.newBuilder()
                .setReplyToMsgId(888L)
                .setReplyToContent("被引用原文")
                .setReplyToUserId(777L)
                .setReplyToNickname("张三")
                .setReplyToFormat(1)
                .build();
        C2CSendReq req = C2CSendReq.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(
                        "550e8400-e29b-41d4-a716-446655440000"))
                .setMsgId(999L)
                .setFrom(1001L)
                .setTo(1002L)
                .setFormat(1)
                .setContent("回复内容")
                .setTime(System.currentTimeMillis())
                .setReplyInfo(replyInfo)
                .build();

        C2CSendMsgAO ao = strategy.convertToAO(req);

        assertEquals("888", ao.getReplyToMsgId());
        assertEquals("被引用原文", ao.getReplyToContent());
        assertEquals("777", ao.getReplyToUserId());
        assertEquals("张三", ao.getReplyToNickname());
    }

    @Test
    void convertToAO_noReplyInfo_leavesReplyFieldsNull() {
        C2CMsgSendProtoStrategyImpl strategy = new C2CMsgSendProtoStrategyImpl();

        C2CSendReq req = C2CSendReq.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(
                        "550e8400-e29b-41d4-a716-446655440000"))
                .setMsgId(999L)
                .setFrom(1001L)
                .setTo(1002L)
                .setFormat(1)
                .setContent("普通消息")
                .setTime(System.currentTimeMillis())
                .build();

        C2CSendMsgAO ao = strategy.convertToAO(req);

        assertTrue(ao.getReplyToMsgId() == null || ao.getReplyToMsgId().isEmpty());
    }

    @Test
    void buildPushMsgResp_setsReplyInfo_onDownstreamPush() {
        C2CMsgSendProtoStrategyImpl strategy = new C2CMsgSendProtoStrategyImpl();

        C2CSendMsgAO packet = new C2CSendMsgAO();
        packet.setClientMsgId("550e8400-e29b-41d4-a716-446655440000");
        packet.setMsgId("999");
        packet.setFromUserId("1001");
        packet.setToUserId("1002");
        packet.setMsgFormat(1);
        packet.setMsgContent("回复内容");
        packet.setMsgCreateTime(System.currentTimeMillis());
        packet.setReplyToMsgId("888");
        packet.setReplyToContent("被引用原文");
        packet.setReplyToUserId("777");
        packet.setReplyToNickname("张三");

        com.xzll.grpc.C2CMsgPush push = strategy.buildPushMsgResp(packet);

        assertTrue(push.hasReplyInfo());
        assertEquals(888L, push.getReplyInfo().getReplyToMsgId());
        assertEquals("被引用原文", push.getReplyInfo().getReplyToContent());
        assertEquals(777L, push.getReplyInfo().getReplyToUserId());
        assertEquals("张三", push.getReplyInfo().getReplyToNickname());
    }

    @Test
    void buildPushMsgResp_noReplyInfo_doesNotSetField() {
        C2CMsgSendProtoStrategyImpl strategy = new C2CMsgSendProtoStrategyImpl();

        C2CSendMsgAO packet = new C2CSendMsgAO();
        packet.setClientMsgId("550e8400-e29b-41d4-a716-446655440000");
        packet.setMsgId("999");
        packet.setFromUserId("1001");
        packet.setToUserId("1002");
        packet.setMsgFormat(1);
        packet.setMsgContent("普通消息");
        packet.setMsgCreateTime(System.currentTimeMillis());

        com.xzll.grpc.C2CMsgPush push = strategy.buildPushMsgResp(packet);

        assertTrue(!push.hasReplyInfo());
    }
}
