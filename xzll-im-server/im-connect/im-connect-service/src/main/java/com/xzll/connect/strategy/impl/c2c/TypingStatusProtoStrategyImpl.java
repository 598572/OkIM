package com.xzll.connect.strategy.impl.c2c;

import com.google.protobuf.ByteString;
import com.google.protobuf.InvalidProtocolBufferException;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.pojo.dto.ReceiveUserDataDTO;
import com.xzll.connect.strategy.MsgHandlerCommonAbstract;
import com.xzll.connect.strategy.ProtoMsgHandlerStrategy;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.MsgType;
import com.xzll.grpc.TypingStatusReq;
import com.xzll.grpc.TypingStatusPush;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;

/**
 * @Author: xiaomei (AI)
 * @Description: 输入状态 Protobuf 处理器
 *
 * 处理流程：
 * 1. 客户端发送 TYPING_STATUS 消息（输入中/停止输入）
 * 2. 服务端解析 TypingStatusReq
 * 3. 查找接收方是否在线
 * 4. 构建 TypingStatusPush 推送给接收方
 * 5. 接收方客户端显示"对方正在输入..."
 *
 * 注意：输入状态是实时性消息，不需要离线存储，不需要重推机制
 */
@Slf4j
@Service
public class TypingStatusProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[Protobuf输入状态]_";

    @Resource
    private RedissonUtils redissonUtils;

    @Override
    public MsgType supportMsgType() {
        return MsgType.TYPING_STATUS;
    }

    @Override
    public void exchange(io.netty.channel.ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        try {
            // 解析 TypingStatusReq
            TypingStatusReq req = TypingStatusReq.parseFrom(protoRequest.getPayload());

            String fromUserId = String.valueOf(req.getFromUserId());
            String toUserId = String.valueOf(req.getToUserId());
            int typingType = req.getTypingType();
            int chatType = req.getChatType();

            log.debug("{}收到输入状态 - fromUserId: {}, toUserId: {}, typingType: {}, chatType: {}",
                TAG, fromUserId, toUserId, typingType, chatType);

            // 构建 TypingStatusPush
            TypingStatusPush.Builder pushBuilder = TypingStatusPush.newBuilder()
                .setFromUserId(req.getFromUserId())
                .setToUserId(req.getToUserId())
                .setTypingType(typingType)
                .setChatType(chatType);

            // 群聊时设置 groupId（复用 toUserId 字段作为 groupId）
            if (chatType == 2) {
                pushBuilder.setGroupId(req.getToUserId());
            }

            // TODO: 查询发送者昵称，群聊时需要显示
            // 暂时使用空字符串，后续可通过用户服务查询
            pushBuilder.setFromNickname("");

            TypingStatusPush push = pushBuilder.build();

            // 查找目标用户的连接信息
            ReceiveUserDataDTO receiveUserData = super.getReceiveUserDataTemplate(toUserId, this.redissonUtils);

            Channel targetChannel = receiveUserData.getTargetChannel();
            String userStatus = receiveUserData.getUserStatus();

            // 推送输入状态给目标用户
            if (null != targetChannel && ImConstant.UserStatus.ON_LINE.getValue().toString().equals(userStatus)) {
                sendPushMsg(targetChannel, push);
                log.debug("{}输入状态已推送给用户 toUserId={}", TAG, toUserId);
            }
            // 输入状态是实时消息，离线用户不需要处理

        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析 protobuf 消息失败", TAG, e);
        }
    }

    /**
     * 发送输入状态推送消息
     */
    private void sendPushMsg(Channel targetChannel, TypingStatusPush push) {
        try {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.TYPING_STATUS_PUSH)
                .setPayload(ByteString.copyFrom(push.toByteArray()))
                .setCode(ProtoResponseCode.SUCCESS)
                .build();

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);
            targetChannel.writeAndFlush(new BinaryWebSocketFrame(buf))
                .addListener(future -> {
                    if (!future.isSuccess()) {
                        log.warn("{}输入状态推送失败", TAG, future.cause());
                    }
                });
        } catch (Exception e) {
            log.error("{}发送输入状态推送异常", TAG, e);
        }
    }
}
