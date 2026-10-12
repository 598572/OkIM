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
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.Objects;

/**
 * 发起通话信令处理器
 * 处理客户端发起的音视频通话请求，推送给接收人
 */
@Slf4j
@Service
public class CallOfferProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[Protobuf通话发起]_";

    @Resource
    private RedissonUtils redissonUtils;

    @Override
    public MsgType supportMsgType() {
        return MsgType.CALL_OFFER;
    }

    @Override
    public void exchange(io.netty.channel.ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        log.debug("{}开始处理通话发起信令", TAG);

        try {
            CallOfferReq req = CallOfferReq.parseFrom(protoRequest.getPayload());
            log.debug("{}收到通话发起 - from: {}, to: {}, callType: {}, roomName: {}",
                    TAG, req.getFrom(), req.getTo(), req.getCallType(), req.getRoomName());

            String toUserId = ProtoConverterUtil.longToSnowflakeString(req.getTo());

            // 获取接收人在线状态
            ReceiveUserDataDTO receiveUserData = super.getReceiveUserDataTemplate(toUserId, this.redissonUtils);
            Channel targetChannel = receiveUserData.getTargetChannel();
            String userStatus = receiveUserData.getUserStatus();

            // 构建推送消息
            CallPush callPush = CallPush.newBuilder()
                    .setSessionId(req.getSessionId())
                    .setFrom(req.getFrom())
                    .setTo(req.getTo())
                    .setCallType(req.getCallType())
                    .setRoomName(req.getRoomName())
                    .setFromUserName(req.getFromUserName())
                    .setFromUserAvatar(req.getFromUserAvatar())
                    .setTime(System.currentTimeMillis())
                    .build();

            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.CALL_PUSH)
                    .setPayload(com.google.protobuf.ByteString.copyFrom(callPush.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            if (null != targetChannel && Objects.equals(ImConstant.UserStatus.ON_LINE.getValue().toString(), userStatus)) {
                // 用户在线，直接推送
                byte[] bytes = response.toByteArray();
                ByteBuf buf = Unpooled.wrappedBuffer(bytes);
                targetChannel.writeAndFlush(new BinaryWebSocketFrame(buf));
                log.debug("{}通话邀请已推送 - toUserId: {}", TAG, toUserId);
            } else {
                // 用户离线，这里可以触发MobPush推送通知（后续集成）
                log.debug("{}接收人离线 - toUserId: {}", TAG, toUserId);
                // TODO: 调用MobPush推送通话邀请通知
            }

        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析protobuf消息失败", TAG, e);
        }
    }

    @Override
    public WebBaseResponse receiveAndSendMsg(ImProtoRequest protoRequest) {
        // 跨服务器转发处理（与exchange逻辑类似，但不需要保存消息）
        log.debug("{}【receiveAndSendMsg】目标服务器接收通话信令", TAG);
        try {
            CallOfferReq req = CallOfferReq.parseFrom(protoRequest.getPayload());
            String toUserId = ProtoConverterUtil.longToSnowflakeString(req.getTo());

            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserId);
            if (targetChannel != null && targetChannel.isActive()) {
                CallPush callPush = CallPush.newBuilder()
                        .setSessionId(req.getSessionId())
                        .setFrom(req.getFrom())
                        .setTo(req.getTo())
                        .setCallType(req.getCallType())
                        .setRoomName(req.getRoomName())
                        .setFromUserName(req.getFromUserName())
                        .setFromUserAvatar(req.getFromUserAvatar())
                        .setTime(System.currentTimeMillis())
                        .build();

                ImProtoResponse response = ImProtoResponse.newBuilder()
                        .setType(MsgType.CALL_PUSH)
                        .setPayload(com.google.protobuf.ByteString.copyFrom(callPush.toByteArray()))
                        .setCode(ProtoResponseCode.SUCCESS)
                        .build();

                targetChannel.writeAndFlush(new BinaryWebSocketFrame(
                        Unpooled.wrappedBuffer(response.toByteArray())));
                log.debug("{}【跨服务器】通话邀请已推送 - toUserId: {}", TAG, toUserId);
            }
            return WebBaseResponse.returnResultSuccess("通话信令转发成功");
        } catch (Exception e) {
            log.error("{}【receiveAndSendMsg】异常", TAG, e);
            return WebBaseResponse.returnResultError("转发失败: " + e.getMessage());
        }
    }
}
