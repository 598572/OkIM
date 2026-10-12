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
 * 接听/拒绝通话信令处理器
 */
@Slf4j
@Service
public class CallAnswerProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[Protobuf通话应答]_";

    @Resource
    private RedissonUtils redissonUtils;

    @Override
    public MsgType supportMsgType() {
        return MsgType.CALL_ANSWER;
    }

    @Override
    public void exchange(io.netty.channel.ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        try {
            CallAnswerReq req = CallAnswerReq.parseFrom(protoRequest.getPayload());
            log.debug("{}收到通话应答 - sessionId: {}, from: {}, to: {}, action: {}",
                    TAG, req.getSessionId(), req.getFrom(), req.getTo(), req.getAction());

            String toUserId = ProtoConverterUtil.longToSnowflakeString(req.getTo());
            forwardToUser(req, toUserId);

        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析protobuf消息失败", TAG, e);
        }
    }

    @Override
    public WebBaseResponse receiveAndSendMsg(ImProtoRequest protoRequest) {
        try {
            CallAnswerReq req = CallAnswerReq.parseFrom(protoRequest.getPayload());
            String toUserId = ProtoConverterUtil.longToSnowflakeString(req.getTo());
            forwardToUser(req, toUserId);
            return WebBaseResponse.returnResultSuccess("应答信令转发成功");
        } catch (Exception e) {
            log.error("{}【receiveAndSendMsg】异常", TAG, e);
            return WebBaseResponse.returnResultError("转发失败: " + e.getMessage());
        }
    }

    private void forwardToUser(CallAnswerReq req, String toUserId) {
        ReceiveUserDataDTO receiveUserData = super.getReceiveUserDataTemplate(toUserId, this.redissonUtils);
        Channel targetChannel = receiveUserData.getTargetChannel();
        String userStatus = receiveUserData.getUserStatus();

        if (null != targetChannel && Objects.equals(ImConstant.UserStatus.ON_LINE.getValue().toString(), userStatus)) {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.CALL_ANSWER)
                    .setPayload(com.google.protobuf.ByteString.copyFrom(req.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            targetChannel.writeAndFlush(new BinaryWebSocketFrame(
                    Unpooled.wrappedBuffer(response.toByteArray())));
            log.debug("{}通话应答已推送 - toUserId: {}, action: {}", TAG, toUserId, req.getAction());
        } else {
            log.warn("{}通话应答接收人离线 - toUserId: {}", TAG, toUserId);
        }
    }
}
