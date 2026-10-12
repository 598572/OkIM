package com.xzll.business.handler.c2c;

import com.xzll.business.service.C2CSaveResult;
import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImC2CMsgRecordService;
import com.xzll.business.service.impl.ServerAckSimpleRetryService;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.util.ProtoConverterUtil;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Component;

import java.util.concurrent.CompletableFuture;

/**
 * @Author: hzz
 * @Date: 2024/6/16 20:23:33
 * @Description: 发送单聊消息处理器
 */
@Slf4j
@Component
public class C2CSendMsgHandler {

    @Autowired(required = false)
    private ImC2CMsgRecordService imC2CMsgRecordService;
    @Resource
    private ServerAckSimpleRetryService serverAckSimpleRetryService;
    @Resource
    private ChatListService chatListService;
    @Resource
    private com.xzll.business.service.AssistantIndexEventPublisher assistantIndexEventPublisher;

    // ch08批C：与 connect 侧同名配置键——ACK 前移开启时 business 停发 ServerAckPush（防双 ACK 责任混乱）
    @org.springframework.beans.factory.annotation.Value("${im.connect.ack.early-ack-enabled:false}")
    private boolean earlyAckEnabled;

    /**
     * 单聊消息处理 - 使用gRPC发送
     *
     * @param dto 消息数据传输对象
     */
    public void sendC2CMsgDeal(C2CSendMsgAO dto) {
        long startTime = System.currentTimeMillis();

        if (log.isDebugEnabled()) {
            // ch08批A(P01)：逐消息生命周期日志降 DEBUG，错误/告警路径保留 INFO 以上
            log.debug("【C2CSendMsgHandler开始】处理在线消息 - clientMsgId: {}, msgId: {}, from: {}, to: {}",
                    dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), dto.getToUserId());
        }

        // 1. 保存消息到数据库（ch08批B1(R03)：幂等插入三态）
        C2CSaveResult saveResult = C2CSaveResult.FAILED;
        if (imC2CMsgRecordService != null) {
            long dbStart = System.currentTimeMillis();
            saveResult = imC2CMsgRecordService.saveC2CMsg(dto);
            long dbCost = System.currentTimeMillis() - dbStart;
            if (log.isDebugEnabled()) {
                log.debug("【C2CSendMsgHandler-消息保存】MongoDB消息保存结果: {}, 耗时: {}ms - clientMsgId: {}, msgId: {}",
                        saveResult, dbCost, dto.getClientMsgId(), dto.getMsgId());
            }
        } else {
            log.warn("【C2CSendMsgHandler-跳过存储】MongoDB服务未启用，跳过消息存储 - clientMsgId: {}, msgId: {}",
                    dto.getClientMsgId(), dto.getMsgId());
        }

        // 2. ch08批B1(R01)：持久化失败必须抛异常转 MQ 重试（RECONSUME_LATER），禁止静默 CONSUME_SUCCESS 丢消息
        if (saveResult == C2CSaveResult.FAILED) {
            throw new com.xzll.business.exception.MsgPersistFailedException(
                    "单聊消息保存失败 - clientMsgId: " + dto.getClientMsgId() + ", msgId: " + dto.getMsgId());
        }

        // 3. 更新会话列表 + 发送ACK
        // ch08批B1(R03)：仅首次插入更新会话元数据（重复消费跳过有状态副作用）；ServerAck 幂等安全可补发
        //（闭合"首次落库成功但进程崩溃未发 ACK → 客户端无限重发"窗口）
        updateChatListAndSendAck(dto, saveResult.isFirstInsert());

        // 第12章 CH12-B：落库后索引通知（仅首次插入；发布失败不影响主链路，由发布器内部兜底）
        if (saveResult.isFirstInsert()) {
            assistantIndexEventPublisher.publishNotify(dto.getChatId(), "C2C",
                    dto.getMsgId(), dto.getMsgCreateTime());
        }

        long costTime = System.currentTimeMillis() - startTime;
        if (log.isDebugEnabled()) {
            log.debug("【C2CSendMsgHandler完成】在线消息处理完成 - 耗时: {}ms, clientMsgId: {}, msgId: {}",
                    costTime, dto.getClientMsgId(), dto.getMsgId());
        }
    }

    /**
     * ch08 v21：批量落库入口（RocketMQ 整批交付，上限=nacos consumeMessageBatchMaxSize）。
     * - 聚合落库：unordered insertMany 一轮网络调用（Mongo 写风暴治理的根源项）；
     * - 任一 FAILED → 整批抛 MsgPersistFailedException 转 MQ 重投（重投后逐条幂等兜底）；
     * - 会话元数据仅对 firstInsert 逐条更新（与单条语义一致）；
     * - ACK：early-ack 开启时 business 停发（与单条语义一致）。
     */
    public void sendC2CMsgDealBatch(java.util.List<C2CSendMsgAO> dtos) {
        if (dtos == null || dtos.isEmpty()) {
            return;
        }
        if (dtos.size() == 1) {
            sendC2CMsgDeal(dtos.get(0));
            return;
        }

        // 1. 批量幂等落库
        com.xzll.business.dto.C2CBatchSaveResult batchResult =
                imC2CMsgRecordService.saveC2CMsgBatch(dtos);
        // ch08批B1(R01)同源语义：存在 FAILED 条目 → 整批转 MQ 重试（重投后逐条幂等，重复消费安全）
        if (batchResult.hasFailed()) {
            throw new com.xzll.business.exception.MsgPersistFailedException(
                    "批量保存存在失败条目 - failed=" + batchResult.getFailedDtos().size()
                            + "/" + dtos.size());
        }

        // 2. 会话元数据：仅对本次首次插入的条目更新（重复消费跳过有状态副作用）
        for (C2CSendMsgAO dto : batchResult.getFirstInsertDtos()) {
            // 第12章 CH12-B：落库后索引通知（批量路径，仅首次插入；发布器内部兜底不抛）
            assistantIndexEventPublisher.publishNotify(dto.getChatId(), "C2C",
                    dto.getMsgId(), dto.getMsgCreateTime());
            try {
                chatListService.updateChatListMetadata(
                        dto.getToUserId(), dto.getChatId(), dto.getMsgId(),
                        dto.getFromUserId(), dto.getMsgCreateTime());
            } catch (Exception e) {
                log.error("【C2CSendMsgHandler-会话列表失败】toUserId: {}, chatId: {}, msgId: {}",
                        dto.getToUserId(), dto.getChatId(), dto.getMsgId(), e);
            }
        }

        // 3. ACK：early-ack 开启时 connect 已确认发送方，business 停发（与单条语义一致）
        if (earlyAckEnabled) {
            if (log.isDebugEnabled()) {
                log.debug("【C2CSendMsgHandler-ACK前移】批量处理 {} 条均跳过 ServerAck", dtos.size());
            }
            return;
        }
        for (C2CSendMsgAO dto : dtos) {
            com.xzll.grpc.ServerAckPush ackPush = com.xzll.grpc.ServerAckPush.newBuilder()
                    .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(dto.getClientMsgId()))
                    .setMsgId(ProtoConverterUtil.snowflakeStringToLong(dto.getMsgId()))
                    .setToUserId(ProtoConverterUtil.snowflakeStringToLong(dto.getFromUserId()))
                    .setMsgReceivedStatus(com.xzll.common.constant.MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode())
                    .setReceiveTime(System.currentTimeMillis())
                    .build();
            serverAckSimpleRetryService.sendServerAckWithRetry(ackPush);
        }
    }

    /**
     * 更新会话列表并发送ACK
     *
     * @param firstInsert true=本次消费首次插入（执行会话元数据更新）；false=幂等重复（跳过有状态副作用）
     */
    private void updateChatListAndSendAck(C2CSendMsgAO dto, boolean firstInsert) {
        // 更新Redis会话列表元数据（接收方）——重复消费跳过，未读不重复递增（元数据 Lua 内另有 msgId 去重兜底）
        if (firstInsert) {
            try {
                chatListService.updateChatListMetadata(
                        dto.getToUserId(),  // 接收方
                        dto.getChatId(),
                        dto.getMsgId(),
                        dto.getFromUserId(),
                        dto.getMsgCreateTime()
                );
                log.debug("【C2CSendMsgHandler-会话列表更新】更新接收方会话列表元数据成功 - toUserId: {}, chatId: {}, msgId: {}",
                        dto.getToUserId(), dto.getChatId(), dto.getMsgId());
            } catch (Exception e) {
                log.error("【C2CSendMsgHandler-会话列表失败】更新接收方会话列表元数据失败 - toUserId: {}, chatId: {}, msgId: {}",
                        dto.getToUserId(), dto.getChatId(), dto.getMsgId(), e);
            }
        }

        if (log.isDebugEnabled()) {
            log.debug("【C2CSendMsgHandler-构建ACK】开始构建服务端ACK - clientMsgId: {}, msgId: {}, from: {}, to: {}",
                    dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), dto.getToUserId());
        }

        // ch08批C：ACK 前移开启时 connect 已确认发送方，business 停发（混部窗口双 ACK 亦幂等无害）
        if (earlyAckEnabled) {
            if (log.isDebugEnabled()) {
                log.debug("【C2CSendMsgHandler-ACK前移】connect 已提前确认，business 跳过 ServerAck - msgId: {}", dto.getMsgId());
            }
            return;
        }

        // 发送server_ack（优化后：使用fixed64和bytes，删除chatId和ackTextDesc）
        com.xzll.grpc.ServerAckPush ackPush = com.xzll.grpc.ServerAckPush.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(dto.getClientMsgId())) // UUID string -> bytes
                .setMsgId(ProtoConverterUtil.snowflakeStringToLong(dto.getMsgId())) // string -> fixed64
                //此时toUser是消息发送方 所以这里是fromUserId
                .setToUserId(ProtoConverterUtil.snowflakeStringToLong(dto.getFromUserId())) // string -> fixed64
                // chatId 已删除，客户端根据from+to动态拼接
                // ackTextDesc 已删除，客户端本地化显示
                .setMsgReceivedStatus(com.xzll.common.constant.MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode())
                .setReceiveTime(System.currentTimeMillis())
                .build();

        if (log.isDebugEnabled()) {
            log.debug("【C2CSendMsgHandler-ACK构建完成】ServerAckPush构建完成 - clientMsgId: {}, msgId: {}, toUserId: {}, status: {}",
                    dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), ackPush.getMsgReceivedStatus());
        }

        // 使用MQ重试serve ack服务
        CompletableFuture<Boolean> future = serverAckSimpleRetryService.sendServerAckWithRetry(ackPush);

        // 异步处理结果
        future.thenAccept(success -> {
            if (success) {
                if (log.isDebugEnabled()) {
                    log.debug("【C2CSendMsgHandler-ACK发送成功】在线消息服务端ACK发送成功（MQ重试） - clientMsgId: {}, msgId: {}, from: {}",
                            dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId());
                }
            } else {
                log.error("【C2CSendMsgHandler-ACK最终失败】在线消息服务端ACK(MQ重试)最终失败 - clientMsgId: {}, msgId: {}, from: {}",
                        dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId());
            }
        }).exceptionally(throwable -> {
            log.error("【C2CSendMsgHandler-ACK重试异常】在线消息服务端ACK(MQ重试)异常 - clientMsgId: {}, msgId: {}, from: {}, error: {}",
                    dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), throwable.getMessage(), throwable);
            return null;
        });

        if (log.isDebugEnabled()) {
            log.debug("【C2CSendMsgHandler-ACK提交】gRPC服务端ACK发送任务已提交 - clientMsgId: {}, msgId: {}, from: {}",
                    dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId());
        }
    }

}
