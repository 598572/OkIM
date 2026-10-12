package com.xzll.business.handler.c2c;

import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImC2CMsgRecordService;

import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.grpc.GrpcMessageService;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;
import jakarta.annotation.Resource;
import java.util.concurrent.CompletableFuture;

/**
 * @Author: hzz
 * @Date: 2024/6/16 20:23:33
 * @Description: 客户端接收消息后ack处理器 - 已升级为gRPC
 */
@Slf4j
@Component
public class C2CClientReceivedAckMsgHandler {

    // v21：目标离线的 ACK 推送失败计数与限速日志（预期条件，见 whenComplete 处注释）
    private static final java.util.concurrent.atomic.LongAdder CLIENT_ACK_FAIL_COUNT =
            new java.util.concurrent.atomic.LongAdder();
    private static volatile long CLIENT_ACK_FAIL_LAST_LOG_MS = 0;

    @org.springframework.beans.factory.annotation.Autowired(required = false)
    private ImC2CMsgRecordService imC2CMsgRecordService;
    @Resource
    private GrpcMessageService grpcMessageService;
    @Resource
    private ChatListService chatListService;
    public void clientReceivedAckMsgDeal(C2CReceivedMsgAckAO dto) {
        // 水位线机制：已读ACK（status=4）已由 READ_RECEIPT 统一处理，此处忽略旧版已读ACK
        if (MsgStatusEnum.MsgStatus.READED.getCode() == dto.getMsgStatus()) {
            log.debug("忽略旧版 status=4 ACK（已由 READ_RECEIPT 水位线机制处理）: msgId={}", dto.getMsgId());
            return;
        }

        boolean updateResult = true;
        if (imC2CMsgRecordService != null) {
            updateResult = imC2CMsgRecordService.updateC2CMsgReceivedStatus(dto);
        } else {
            log.warn("HBase服务未启用，跳过更新消息状态，注意此举仅适用于开发环境");
        }

        // ch08批B1(R01)：持久化失败必须抛异常转 MQ 重试，禁止静默 CONSUME_SUCCESS 丢状态变更
        if (!updateResult) {
            throw new com.xzll.business.exception.MsgPersistFailedException(
                    "送达状态更新失败 - clientMsgId: " + dto.getClientMsgId() + ", msgId: " + dto.getMsgId());
        }

        //2. 如果是已读消息，清零Redis会话列表的未读数
        if (updateResult && MsgStatusEnum.MsgStatus.READED.getCode() == dto.getMsgStatus()) {
            try {
                // 清零Redis会话列表的未读数
                chatListService.clearUnreadCount(dto.getFromUserId(), dto.getChatId());
                // ch08批A(P01)：送达回执逐条日志降 DEBUG
                log.debug("清零会话列表未读数成功: userId={}, chatId={}", dto.getFromUserId(), dto.getChatId());
            } catch (Exception e) {
                log.error("清零会话列表未读数失败: userId={}, chatId={}", dto.getFromUserId(), dto.getChatId(), e);
                // 这里不抛异常，避免影响消息ACK的主流程
            }
        }

        //3. 【已废弃】（收到未读/已读ack后）删除离线消息缓存
        // 注：已不再使用Redis ZSet保存离线消息，客户端改为主动拉取会话列表
        // redissonUtils.removeZSetByScore(ImConstant.RedisKeyConstant.OFF_LINE_MSG_KEY + dto.getFromUserId(), needDeleteMsgId, needDeleteMsgId);

        //4. 接收方客户端ack发送至发送方
        if (updateResult) {
            pushClientAckToSender(dto);
        }
    }

    /**
     * v22：接收方送达回执推送发送方（从 clientReceivedAckMsgDeal 抽出，供批量 ACK 路径复用：
     * 批量路径的 Mongo 更新已由 batchUpdateC2CMsgReceivedStatus 一次 bulkWrite 完成，
     * 此处只做逐条 gRPC 推送——异步、失败限速聚合）。
     */
    public void pushClientAckToSender(C2CReceivedMsgAckAO dto) {
        com.xzll.grpc.ClientAckPush ackPush = com.xzll.grpc.ClientAckPush.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(dto.getClientMsgId())) // string -> bytes
                .setMsgId(ProtoConverterUtil.snowflakeStringToLong(dto.getMsgId())) // string -> fixed64
                // chatId已从proto删除
                .setToUserId(ProtoConverterUtil.snowflakeStringToLong(dto.getToUserId())) // string -> fixed64
                // ackTextDesc已从proto删除
                .setMsgReceivedStatus(dto.getMsgStatus())
                .setReceiveTime(System.currentTimeMillis()) // long -> fixed64（proto定义）
                .build();
        // 使用gRPC发送客户端ACK - 异步方式
        CompletableFuture<Boolean> future = grpcMessageService.sendClientAck(ackPush);
        future.whenComplete((success, throwable) -> {
            if (throwable != null) {
                // v21：失败=推送时目标已离线（消费滞后+轮末断线交汇的预期条件，无重试）。
                // 限速聚合：1s 一条汇总（原逐条全栈 ERROR 实测 2 分钟 17.8 万条）
                CLIENT_ACK_FAIL_COUNT.increment();
                long now = System.currentTimeMillis();
                if (now - CLIENT_ACK_FAIL_LAST_LOG_MS >= 1000) {
                    CLIENT_ACK_FAIL_LAST_LOG_MS = now;
                    log.warn("发送客户端ACK失败(目标离线，预期条件): 累计{}次，最近一条: {}",
                            CLIENT_ACK_FAIL_COUNT.sum(), throwable.getMessage());
                }
            } else {
                // ch08批A(P01)：送达回执逐条日志降 DEBUG
                log.debug("发送客户端ACK结果: success={}", success);
            }
        });
    }

}
