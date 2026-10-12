package com.xzll.connect.dispatcher;

import com.google.protobuf.ByteString;
import com.google.protobuf.Message;
import com.xzll.grpc.C2CAckReq;
import com.xzll.grpc.C2CSendReq;
import com.xzll.grpc.C2CWithdrawReq;
import com.xzll.grpc.CallAnswerReq;
import com.xzll.grpc.CallEndReq;
import com.xzll.grpc.CallOfferReq;
import com.xzll.grpc.CallRejectReq;
import com.xzll.grpc.GroupAckReq;
import com.xzll.grpc.GroupSendReq;
import com.xzll.grpc.GroupWithdrawReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.MsgType;
import com.xzll.grpc.ReadReceiptReq;
import com.xzll.grpc.TypingStatusReq;
import lombok.extern.slf4j.Slf4j;

/**
 * SEC-18 F1: 绑定身份覆盖（CWE-286/20）。
 * <p>
 * 帧内 from/userId/fromUserId 为客户端可填的不可信字段（round 5 P-11-R2 帧级坐实：
 * 任意连接可伪造任意用户发消息）。本类在帧进入业务处理前，将全部上行 MsgType 的
 * 身份字段统一覆盖为认证阶段绑定到 channel attr(USER_ID_KEY) 的真实 uid。
 * <p>
 * 不可破坏性说明（reviewer 铁律）：群成员校验（GroupMsgWithdraw）、C2C 幂等三态、
 * 已读水位线等 fail-closed 机制代码零改动，覆盖后它们以真实 from 继续生效。
 * <p>
 * gRPC 跨节点中继入口（receiveAndSendMsg）不经此覆盖：该路径无 channel 身份，
 * 由 InternalAuthServerInterceptor 共享密钥（F3）+ 源节点本覆盖共同保障。
 */
@Slf4j
public final class SenderIdentityBinder {

    private SenderIdentityBinder() {
    }

    /**
     * 将帧内身份字段覆盖为绑定 uid。
     *
     * @param boundUid 认证绑定 uid（channel attr(USER_ID_KEY)，token 解析所得，数字形态）
     * @param request  原始帧
     * @return 身份已覆盖的帧（绑定身份缺失/非法时抛 IllegalStateException，fail-closed 丢帧）
     */
    public static ImProtoRequest rebindToBoundIdentity(String boundUid, ImProtoRequest request) {
        if (boundUid == null || boundUid.isEmpty()) {
            throw new IllegalStateException("SEC-18: 绑定身份缺失，拒绝处理帧（fail-closed）");
        }
        final long uid;
        try {
            uid = Long.parseLong(boundUid);
        } catch (NumberFormatException e) {
            throw new IllegalStateException("SEC-18: 绑定身份非法（非数字 uid），拒绝处理帧（fail-closed）");
        }

        // payload 损坏/伪造帧解析失败同样 fail-closed 丢帧
        try {
            return doRebind(uid, request);
        } catch (com.google.protobuf.InvalidProtocolBufferException e) {
            throw new IllegalStateException("SEC-18: 帧解析失败，拒绝处理帧（fail-closed）", e);
        }
    }

    private static ImProtoRequest doRebind(long uid, ImProtoRequest request)
            throws com.google.protobuf.InvalidProtocolBufferException {
        MsgType type = request.getType();
        ByteString payload = request.getPayload();
        switch (type) {
            case C2C_SEND:
                return rebuild(request, type, C2CSendReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            case C2C_ACK:
                return rebuild(request, type, C2CAckReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            case C2C_WITHDRAW:
                return rebuild(request, type, C2CWithdrawReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            case GROUP_SEND:
                return rebuild(request, type, GroupSendReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            case GROUP_ACK:
                return rebuild(request, type, GroupAckReq.parseFrom(payload).toBuilder().setUserId(uid).build());
            case GROUP_WITHDRAW:
                return rebuild(request, type, GroupWithdrawReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            case READ_RECEIPT:
                return rebuild(request, type, ReadReceiptReq.parseFrom(payload).toBuilder().setFromUserId(uid).build());
            case TYPING_STATUS:
                return rebuild(request, type, TypingStatusReq.parseFrom(payload).toBuilder().setFromUserId(uid).build());
            case CALL_OFFER:
                return rebuild(request, type, CallOfferReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            case CALL_ANSWER:
                return rebuild(request, type, CallAnswerReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            case CALL_REJECT:
                return rebuild(request, type, CallRejectReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            case CALL_END:
                return rebuild(request, type, CallEndReq.parseFrom(payload).toBuilder().setFrom(uid).build());
            default:
                // 其余类型（下行推送等）不属于客户端直连上行面——未注册 strategy 的类型在
                // dispatcher 已被 handler==null 拒绝，此处原样放行仅覆盖理论边界。
                return request;
        }
    }

    private static ImProtoRequest rebuild(ImProtoRequest request, MsgType type, Message reboundPayload) {
        return request.toBuilder().setPayload(reboundPayload.toByteString()).build();
    }
}
