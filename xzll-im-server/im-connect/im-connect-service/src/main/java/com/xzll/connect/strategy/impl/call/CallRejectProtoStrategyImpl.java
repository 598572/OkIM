package com.xzll.connect.strategy.impl.call;

import com.google.protobuf.InvalidProtocolBufferException;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.netty.channel.LocalChannelManager;
import com.xzll.connect.pojo.dto.ReceiveUserDataDTO;
import com.xzll.connect.strategy.MsgHandlerCommonAbstract;
import com.xzll.connect.strategy.ProtoMsgHandlerStrategy;
import com.xzll.grpc.*;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.Objects;

/**
 * 拒绝通话信令处理器
 */
@Slf4j
@Service
public class CallRejectProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[Protobuf通话拒绝]_";

    @Resource
    private RedissonUtils redissonUtils;

    @Override
    public MsgType supportMsgType() {
        return MsgType.CALL_REJECT;
    }

    @Override
    public void exchange(io.netty.channel.ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        try {
            CallRejectReq req = CallRejectReq.parseFrom(protoRequest.getPayload());
            log.debug("{}收到通话拒绝 - sessionId: {}, from: {}, to: {}, reason: {}",
                    TAG, req.getSessionId(), req.getFrom(), req.getTo(), req.getReason());

            String toUserId = ProtoConverterUtil.longToSnowflakeString(req.getTo());
            forwardToUser(req, toUserId);

        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析protobuf消息失败", TAG, e);
        }
    }

    @Override
    public WebBaseResponse receiveAndSendMsg(ImProtoRequest protoRequest) {
        try {
            CallRejectReq req = CallRejectReq.parseFrom(protoRequest.getPayload());
            String toUserId = ProtoConverterUtil.longToSnowflakeString(req.getTo());
            forwardToUser(req, toUserId);
            return WebBaseResponse.returnResultSuccess("拒绝信令转发成功");
        } catch (Exception e) {
            log.error("{}【receiveAndSendMsg】异常", TAG, e);
            return WebBaseResponse.returnResultError("转发失败: " + e.getMessage());
        }
    }

    private void forwardToUser(CallRejectReq req, String toUserId) {
        ReceiveUserDataDTO receiveUserData = super.getReceiveUserDataTemplate(toUserId, this.redissonUtils);
        Channel targetChannel = receiveUserData.getTargetChannel();
        String userStatus = receiveUserData.getUserStatus();

        if (null != targetChannel && Objects.equals(ImConstant.UserStatus.ON_LINE.getValue().toString(), userStatus)) {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.CALL_REJECT)
                    .setPayload(com.google.protobuf.ByteString.copyFrom(req.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            targetChannel.writeAndFlush(new BinaryWebSocketFrame(
                    Unpooled.wrappedBuffer(response.toByteArray())));
            log.debug("{}通话拒绝信令已推送 - toUserId: {}", TAG, toUserId);
        } else {
            log.warn("{}通话拒绝接收人离线 - toUserId: {}", TAG, toUserId);
        }
    }
}
