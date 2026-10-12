package com.xzll.connect.strategy.impl.c2c;

import com.google.protobuf.ByteString;
import com.google.protobuf.InvalidProtocolBufferException;
import com.xzll.common.config.GrpcClientConfig;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.grpc.SmartGrpcClientManager;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.request.ReadReceiptAO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.NettyAttrUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.cluster.provider.C2CMsgProvider;
import com.xzll.connect.cluster.provider.GroupMsgProvider;
import com.xzll.connect.netty.channel.LocalChannelManager;
import com.xzll.connect.service.ChatListService;
import com.xzll.connect.pojo.dto.ReceiveUserDataDTO;
import com.xzll.connect.strategy.MsgHandlerCommonAbstract;
import com.xzll.connect.strategy.ProtoMsgHandlerStrategy;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.MessageServiceGrpc;
import com.xzll.grpc.MsgType;
import com.xzll.grpc.ReadReceiptReq;
import com.xzll.grpc.ReadReceiptPush;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.context.annotation.Lazy;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;

/**
 * @Author: hzz / xiaomei (AI)
 * @Description: 已读回执 Protobuf 处理器
 *
 * 处理流程：
 * 1. 客户端发送 READ_RECEIPT 消息（包含已读到的最后一条消息ID）
 * 2. 服务端解析 ReadReceiptReq
 * 3. 查找消息发送方（toUserId）是否在线
 * 4. 本地在线：直接推送 ReadReceiptPush
 * 5. 跨服务器在线：通过 gRPC 转发到目标服务器再推送
 * 6. 消息发送方客户端收到后更新对应消息状态为已读（双勾变蓝）
 */
@Slf4j
@Service
public class ReadReceiptProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[Protobuf已读回执]_";

    @Resource
    private RedissonUtils redissonUtils;

    @Resource
    private SmartGrpcClientManager grpcClientManager;

    @Resource
    private GrpcClientConfig grpcClientConfig;

    @Resource
    private ChatListService chatListService;

    @Resource
    private C2CMsgProvider c2CMsgProvider;

    @Resource
    private GroupMsgProvider groupMsgProvider;

    @Override
    public MsgType supportMsgType() {
        return MsgType.READ_RECEIPT;
    }

    @Override
    public void exchange(io.netty.channel.ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        log.debug("{}开始", TAG);

        try {
            // 解析 ReadReceiptReq
            ReadReceiptReq req = ReadReceiptReq.parseFrom(protoRequest.getPayload());

            String fromUserId = String.valueOf(req.getFromUserId());
            String toUserId = String.valueOf(req.getToUserId());
            long lastReadMsgId = req.getLastReadMsgId();
            int chatType = req.getChatType();

            log.debug("{}收到已读回执 - fromUserId: {}, toUserId: {}, lastReadMsgId: {}, chatType: {}",
                TAG, fromUserId, toUserId, lastReadMsgId, chatType);

            // 水位线机制：重建 chatId，清 Redis 未读数，发 MQ 批量更新数据库
            String chatId;
            if (chatType == 2) {
                // 群聊：toUserId 实际是 groupId
                chatId = ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE, Long.parseLong(toUserId));
            } else {
                // C2C：按小大ID排序构建 chatId
                chatId = ChatIdUtils.buildC2CChatId(ImConstant.DEFAULT_BIZ_TYPE, Long.parseLong(fromUserId), Long.parseLong(toUserId));
            }
            // 清 Redis 未读数
            chatListService.clearUnreadCount(fromUserId, chatId);

            // 发 MQ 事件给 im-business：C2C 批量更新消息状态；群聊 upsert 已读水位线（feat-group-read-count）
            ReadReceiptAO readReceiptAO = new ReadReceiptAO()
                .setChatId(chatId)
                .setFromUserId(fromUserId)
                .setToUserId(toUserId)
                .setLastReadMsgId(String.valueOf(lastReadMsgId))
                .setChatType(chatType);
            if (chatType == 2) {
                // 群聊：toUserId=groupId，发群已读 MQ → im-business upsert 水位线
                groupMsgProvider.sendGroupReadReceiptEvent(readReceiptAO);
            } else {
                c2CMsgProvider.sendReadReceiptEvent(readReceiptAO);
            }

            // 构建 ReadReceiptPush 推送给消息发送方（toUserId）
            ReadReceiptPush push = ReadReceiptPush.newBuilder()
                .setChatId(req.getChatId())
                .setFromUserId(req.getFromUserId())
                .setToUserId(req.getToUserId())
                .setLastReadMsgId(lastReadMsgId)
                .setChatType(chatType)
                .build();

            // 查找目标用户（消息原发送方）的连接信息
            ReceiveUserDataDTO receiveUserData = super.getReceiveUserDataTemplate(toUserId, this.redissonUtils);

            Channel targetChannel = receiveUserData.getTargetChannel();
            String userStatus = receiveUserData.getUserStatus();
            String ipPortStr = receiveUserData.getRouteAddress();

            // 推送已读回执给目标用户
            if (null != targetChannel && ImConstant.UserStatus.ON_LINE.getValue().toString().equals(userStatus)) {
                // 本地在线，直接推送
                sendPushMsg(targetChannel, push);
                log.debug("{}已读回执已推送给本地用户 toUserId={}, lastReadMsgId={}", TAG, toUserId, lastReadMsgId);
            } else if (null == userStatus && null == targetChannel) {
                // 用户离线 - 已读回执不需要离线存储，等用户上线后拉取
                log.debug("{}用户{}离线，跳过已读回执推送", TAG, toUserId);
            } else if (null == targetChannel && ImConstant.UserStatus.ON_LINE.getValue().toString().equals(userStatus)
                    && StringUtils.isNotBlank(ipPortStr)) {
                // 跨服务器转发：通过 gRPC 转发 ReadReceiptReq 到目标服务器
                String targetIp = NettyAttrUtil.getIpStr(ipPortStr);
                int targetPort = grpcClientConfig.getDefaultPort();
                try {
                    SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStubByIP(targetIp, targetPort);
                    MessageServiceGrpc.MessageServiceBlockingStub stub = MessageServiceGrpc.newBlockingStub(
                        stubWrapper.getChannelInfo().getChannel());

                    // 直接转发原始 ImProtoRequest（type=READ_RECEIPT, payload=ReadReceiptReq）
                    ImProtoRequest forwardRequest = ImProtoRequest.newBuilder()
                        .setType(MsgType.READ_RECEIPT)
                        .setPayload(protoRequest.getPayload())
                        .build();

                    com.xzll.grpc.WebBaseResponse response = stub.transferC2CMsg(forwardRequest);
                    log.debug("{}已读回执已跨服务器转发 toUserId={}, targetIp={}:{}, result={}",
                        TAG, toUserId, targetIp, targetPort, response.getCode());
                } catch (Exception e) {
                    log.error("{}跨服务器转发已读回执失败 toUserId={}, targetIp={}:{}, error={}",
                        TAG, toUserId, targetIp, targetPort, e.getMessage(), e);
                }
            } else {
                log.warn("{}用户{}状态异常 - targetChannel: {}, userStatus: {}, ipPort: {}",
                    TAG, toUserId, targetChannel != null ? "存在" : "null", userStatus, ipPortStr);
            }

            log.debug("{}结束", TAG);
        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析 protobuf 消息失败", TAG, e);
        }
    }

    /**
     * 接收跨服务器转发的已读回执，推送给本地用户
     * 注意：Redis 清零和 MQ 事件已在发起方服务器的 exchange() 中完成，此处只负责推送通知
     */
    @Override
    public WebBaseResponse receiveAndSendMsg(ImProtoRequest protoRequest) {
        try {
            ReadReceiptReq req = ReadReceiptReq.parseFrom(protoRequest.getPayload());
            String toUserId = String.valueOf(req.getToUserId());
            long lastReadMsgId = req.getLastReadMsgId();

            log.debug("{}[跨服务器接收]收到转发已读回执 - toUserId={}, lastReadMsgId={}", TAG, toUserId, lastReadMsgId);

            // 查找本地用户 Channel
            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserId);
            if (targetChannel != null) {
                ReadReceiptPush push = ReadReceiptPush.newBuilder()
                    .setChatId(req.getChatId())
                    .setFromUserId(req.getFromUserId())
                    .setToUserId(req.getToUserId())
                    .setLastReadMsgId(lastReadMsgId)
                    .setChatType(req.getChatType())
                    .build();
                sendPushMsg(targetChannel, push);
                log.debug("{}[跨服务器接收]已读回执已推送给本地用户 toUserId={}", TAG, toUserId);
            } else {
                log.warn("{}[跨服务器接收]用户{}不在线，跳过推送", TAG, toUserId);
            }

            return WebBaseResponse.returnResultSuccess("已读回执推送成功");
        } catch (InvalidProtocolBufferException e) {
            log.error("{}[跨服务器接收]解析 protobuf 消息失败", TAG, e);
            return WebBaseResponse.returnResultError("解析消息失败: " + e.getMessage());
        }
    }

    /**
     * 发送已读回执推送消息
     */
    private void sendPushMsg(Channel targetChannel, ReadReceiptPush push) {
        try {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.READ_RECEIPT_PUSH)
                .setPayload(ByteString.copyFrom(push.toByteArray()))
                .setCode(ProtoResponseCode.SUCCESS)
                .build();

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);
            targetChannel.writeAndFlush(new BinaryWebSocketFrame(buf))
                .addListener(future -> {
                    if (future.isSuccess()) {
                        log.debug("{}已读回执推送成功, payloadSize: {} bytes", TAG, bytes.length);
                    } else {
                        log.warn("{}已读回执推送失败", TAG, future.cause());
                    }
                });
        } catch (Exception e) {
            log.error("{}发送已读回执推送异常", TAG, e);
        }
    }
}
