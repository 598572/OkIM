package com.xzll.connect.dispatcher;

import com.google.protobuf.ByteString;
import com.xzll.grpc.C2CAckReq;
import com.xzll.grpc.C2CSendReq;
import com.xzll.grpc.C2CWithdrawReq;
import com.xzll.grpc.CallEndReq;
import com.xzll.grpc.CallAnswerReq;
import com.xzll.grpc.CallOfferReq;
import com.xzll.grpc.CallRejectReq;
import com.xzll.grpc.GroupAckReq;
import com.xzll.grpc.GroupSendReq;
import com.xzll.grpc.GroupWithdrawReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.MsgType;
import com.xzll.grpc.ReadReceiptReq;
import com.xzll.grpc.TypingStatusReq;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

/**
 * SEC-18 F1 绑定身份覆盖单测：
 * 帧内 from/userId/fromUserId 为不可信字段，必须以认证绑定的 uid 覆盖。
 * 纯函数测试，无 netty/Spring 依赖。
 */
class SenderIdentityBinderTest {

    private static final String BOUND_UID = "111";   // 认证绑定的真实身份
    private static final long FORGED_UID = 999L;     // 帧内伪造身份（B 用户）

    private ImProtoRequest req(MsgType type, ByteString payload) {
        return ImProtoRequest.newBuilder().setType(type).setPayload(payload).build();
    }

    /** C2C_SEND：伪造 from=999 被覆盖为绑定 uid=111 */
    @Test
    void sec18f1_forgedFromOverwrittenInC2CSend() throws Exception {
        ByteString payload = C2CSendReq.newBuilder()
                .setFrom(FORGED_UID).setTo(222L).setContent("hi").build().toByteString();

        ImProtoRequest out = SenderIdentityBinder.rebindToBoundIdentity(BOUND_UID, req(MsgType.C2C_SEND, payload));

        assertEquals(BOUND_UID, String.valueOf(C2CSendReq.parseFrom(out.getPayload()).getFrom()));
        assertEquals(222L, C2CSendReq.parseFrom(out.getPayload()).getTo());
    }

    /** 全部 12 个上行 MsgType 的身份字段都被覆盖 */
    @Test
    void sec18f1_allTwelveUplinkTypesRebound() throws Exception {
        assertEquals(BOUND_UID, String.valueOf(C2CAckReq.parseFrom(rebind(MsgType.C2C_ACK,
                C2CAckReq.newBuilder().setFrom(FORGED_UID).build()).getPayload()).getFrom()));
        assertEquals(BOUND_UID, String.valueOf(C2CWithdrawReq.parseFrom(rebind(MsgType.C2C_WITHDRAW,
                C2CWithdrawReq.newBuilder().setFrom(FORGED_UID).build()).getPayload()).getFrom()));
        assertEquals(BOUND_UID, String.valueOf(GroupSendReq.parseFrom(rebind(MsgType.GROUP_SEND,
                GroupSendReq.newBuilder().setFrom(FORGED_UID).build()).getPayload()).getFrom()));
        assertEquals(BOUND_UID, String.valueOf(GroupAckReq.parseFrom(rebind(MsgType.GROUP_ACK,
                GroupAckReq.newBuilder().setUserId(FORGED_UID).build()).getPayload()).getUserId()));
        assertEquals(BOUND_UID, String.valueOf(GroupWithdrawReq.parseFrom(rebind(MsgType.GROUP_WITHDRAW,
                GroupWithdrawReq.newBuilder().setFrom(FORGED_UID).build()).getPayload()).getFrom()));
        assertEquals(BOUND_UID, String.valueOf(ReadReceiptReq.parseFrom(rebind(MsgType.READ_RECEIPT,
                ReadReceiptReq.newBuilder().setFromUserId(FORGED_UID).build()).getPayload()).getFromUserId()));
        assertEquals(BOUND_UID, String.valueOf(TypingStatusReq.parseFrom(rebind(MsgType.TYPING_STATUS,
                TypingStatusReq.newBuilder().setFromUserId(FORGED_UID).build()).getPayload()).getFromUserId()));
        assertEquals(BOUND_UID, String.valueOf(CallOfferReq.parseFrom(rebind(MsgType.CALL_OFFER,
                CallOfferReq.newBuilder().setFrom(FORGED_UID).build()).getPayload()).getFrom()));
        assertEquals(BOUND_UID, String.valueOf(CallAnswerReq.parseFrom(rebind(MsgType.CALL_ANSWER,
                CallAnswerReq.newBuilder().setFrom(FORGED_UID).build()).getPayload()).getFrom()));
        assertEquals(BOUND_UID, String.valueOf(CallRejectReq.parseFrom(rebind(MsgType.CALL_REJECT,
                CallRejectReq.newBuilder().setFrom(FORGED_UID).build()).getPayload()).getFrom()));
        assertEquals(BOUND_UID, String.valueOf(CallEndReq.parseFrom(rebind(MsgType.CALL_END,
                CallEndReq.newBuilder().setFrom(FORGED_UID).build()).getPayload()).getFrom()));
    }

    /** 正常链路回归守卫：from 本来就等于绑定 uid → 覆盖后不变 */
    @Test
    void sec18f1_honestFrameUnchanged() {
        ByteString payload = C2CSendReq.newBuilder()
                .setFrom(111L).setTo(222L).setContent("hi").build().toByteString();

        ImProtoRequest out = SenderIdentityBinder.rebindToBoundIdentity(BOUND_UID, req(MsgType.C2C_SEND, payload));

        assertEquals(payload, out.getPayload());
    }

    /** 无身份字段的类型原样通过（fail-open 仅限白名单枚举外的既有类型，客户端直连面到不了——handler==null 先拒） */
    @Test
    void sec18f1_typeWithoutIdentityUntouched() {
        ByteString payload = C2CSendReq.newBuilder().setFrom(FORGED_UID).build().toByteString();
        ImProtoRequest out = SenderIdentityBinder.rebindToBoundIdentity(BOUND_UID, req(MsgType.C2C_MSG_PUSH, payload));
        assertEquals(payload, out.getPayload());
    }

    /** fail-closed：绑定身份缺失（null/空/非数字）→ 拒绝处理（抛出，由 dispatcher catch 丢帧） */
    @Test
    void sec18f1_missingOrMalformedBoundUidRejected() {
        ByteString payload = C2CSendReq.newBuilder().setFrom(FORGED_UID).build().toByteString();

        assertThrows(IllegalStateException.class,
                () -> SenderIdentityBinder.rebindToBoundIdentity(null, req(MsgType.C2C_SEND, payload)));
        assertThrows(IllegalStateException.class,
                () -> SenderIdentityBinder.rebindToBoundIdentity("", req(MsgType.C2C_SEND, payload)));
        assertThrows(IllegalStateException.class,
                () -> SenderIdentityBinder.rebindToBoundIdentity("test_user_123", req(MsgType.C2C_SEND, payload)));
    }

    private ImProtoRequest rebind(MsgType type, com.google.protobuf.Message msg) {
        return SenderIdentityBinder.rebindToBoundIdentity(BOUND_UID,
                req(type, msg.toByteString()));
    }
}
