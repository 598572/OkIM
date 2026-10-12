package com.xzll.connect.strategy.impl.group;

import com.google.protobuf.InvalidProtocolBufferException;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.pojo.request.GroupAckMsgAO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.connect.cluster.provider.GroupMsgProvider;
import com.xzll.connect.strategy.MsgHandlerCommonAbstract;
import com.xzll.connect.strategy.ProtoMsgHandlerStrategy;
import com.xzll.grpc.GroupAckReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.ChannelHandlerContext;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.Collections;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 群聊消息ACK策略（MQ广播方案）
 *
 * 核心职责：
 * 1. 接收客户端发送的群聊消息ACK确认
 * 2. 校验用户是否在群中
 * 3. 发送MQ广播消息（由各服务器消费后推送ACK状态更新）
 * 4. 返回成功响应
 *
 * MQ广播方案特点：
 * - 不遍历成员列表
 * - 不跨服务器gRPC调用
 * - 只负责发送MQ，由各服务器消费MQ后推送ACK状态
 */
@Slf4j
@Service
public class GroupMsgAckProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[群聊消息ACK策略]_";

    @Resource
    private GroupMsgProvider groupMsgProvider;

    @Override
    public MsgType supportMsgType() {
        return MsgType.GROUP_ACK;
    }

    /**
     * 处理客户端发送的群聊消息ACK确认（MQ广播方案）
     *
     * 流程说明：
     * 1. 解析 GroupAckReq
     * 2. 校验用户是否在群中
     * 3. 发送MQ广播消息
     * 4. 返回成功响应
     */
    @Override
    public void exchange(ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        log.debug("{}客户端发送群聊ACK_开始", TAG);

        try {
            // 打印 ImProtoRequest 详细信息
            log.debug("{}收到客户端消息 - 消息类型: {}, Payload大小: {} bytes",
                TAG, protoRequest.getType(), protoRequest.getPayload().size());

            // 解析 GroupAckReq
            GroupAckReq req = GroupAckReq.parseFrom(protoRequest.getPayload());

            // 打印消息详细内容
            log.debug("{}消息详情 - msgId: {}, userId: {}, groupId: {}, status: {}",
                TAG, req.getMsgId(), req.getUserId(), req.getGroupId(), req.getStatus());

            // 参数校验（fixed64不会为空，但需要检查是否>0）
            if (req.getMsgId() <= 0 || req.getUserId() <= 0 || req.getGroupId() <= 0) {
                log.warn("{}缺少必填参数 - msgId: {}, userId: {}, groupId: {}",
                    TAG, req.getMsgId(), req.getUserId(), req.getGroupId());
                sendErrorResponse(ctx);
                return;
            }

            // 转换为内部 AO 对象
            GroupAckMsgAO packet = convertToAO(req);

            // 【步骤3】ch08 批 F（P0 优化）：status=3（送达回执）无服务端记账价值——
            // 未读清理只认 status=4，已读真相源=im_group_member_read_watermark（type=14 链路）。
            // 不再发 MQ 广播：消除每条群消息 N 倍的 ACK 回执洪水（实测 86 万条/轮），
            // 直接回成功响应。status=4（已读）保留 MQ 记账（低频）。
            if (packet.getMsgStatus() == null || packet.getMsgStatus() == 3) {
                if (log.isDebugEnabled()) {
                    log.debug("{}【送达回执本地闭环】status=3 不再广播MQ - groupId:{}, msgId:{}, userId:{}",
                        TAG, packet.getGroupId(), packet.getMsgId(), packet.getUserId());
                }
                sendSuccessResponse(ctx, packet);
                return;
            }

            // 【步骤3.1】发送MQ广播消息（status=4 已读：记账给所有群成员所在的服务器）
            boolean sendResult = groupMsgProvider.sendGroupAckMsg(packet);
            if (!sendResult) {
                log.error("{}【MQ发送失败】往MQ发送群ACK消息失败 - groupId:{}, msgId:{}, userId:{}",
                    TAG, packet.getGroupId(), packet.getMsgId(), packet.getUserId());
                sendErrorResponse(ctx);
                return;
            }

            log.debug("{}【MQ发送成功】往MQ发送群ACK消息成功 - groupId:{}, msgId:{}, userId:{}",
                TAG, packet.getGroupId(), packet.getMsgId(), packet.getUserId());

            // 【步骤4】返回成功响应给客户端
            sendSuccessResponse(ctx, packet);

            log.debug("{}客户端发送群聊ACK_结束", TAG);

        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析 protobuf 消息失败", TAG, e);
            sendErrorResponse(ctx);
        } catch (Exception e) {
            log.error("{}处理群聊ACK异常", TAG, e);
            sendErrorResponse(ctx);
        }
    }

    /**
     * 将 GroupAckReq 转换为 GroupAckMsgAO
     */
    private GroupAckMsgAO convertToAO(GroupAckReq req) {
        GroupAckMsgAO ao = new GroupAckMsgAO();

        // fixed64 -> string
        String msgId = ProtoConverterUtil.longToSnowflakeString(req.getMsgId());
        ao.setMsgId(msgId);
        ao.setUserId(ProtoConverterUtil.longToSnowflakeString(req.getUserId()));
        ao.setGroupId(ProtoConverterUtil.longToSnowflakeString(req.getGroupId()));
        ao.setMsgStatus(req.getStatus());

        // 预留批量已读，暂用单个msgId
        ao.setMsgIds(Collections.singletonList(msgId));

        // chatId 根据groupId生成（群聊会话ID）
        ao.setChatId(ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE, req.getGroupId()));

        return ao;
    }

    /**
     * 发送成功响应
     */
    private void sendSuccessResponse(ChannelHandlerContext ctx, GroupAckMsgAO packet) {
        try {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.GROUP_ACK)
                .setCode(ProtoResponseCode.SUCCESS)
                .build();

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);

            ctx.writeAndFlush(new BinaryWebSocketFrame(buf))
                .addListener(future -> {
                    if (future.isSuccess()) {
                        log.debug("{}【发送响应成功】msgId: {}", TAG, packet.getMsgId());
                    } else {
                        log.warn("{}【发送响应失败】msgId: {}", TAG, packet.getMsgId());
                    }
                });

        } catch (Exception e) {
            log.error("{}发送成功响应异常 - msgId:{}", TAG, packet.getMsgId(), e);
        }
    }

    /**
     * 发送错误响应
     */
    private void sendErrorResponse(ChannelHandlerContext ctx) {
        try {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.GROUP_ACK)
                .setCode(ProtoResponseCode.PARAM_ERROR)
                .build();

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);

            ctx.writeAndFlush(new BinaryWebSocketFrame(buf));

        } catch (Exception e) {
            log.error("{}发送错误响应异常", TAG, e);
        }
    }
}
