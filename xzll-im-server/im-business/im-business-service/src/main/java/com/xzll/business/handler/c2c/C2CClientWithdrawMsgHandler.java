package com.xzll.business.handler.c2c;


import com.xzll.business.service.ImC2CMsgRecordService;


import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.grpc.GrpcMessageService;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.concurrent.CompletableFuture;

/**
 * @Author: hzz
 * @Date: 2024/6/16 20:23:33
 * @Description: 客户端响应的ack消息 处理器
 */
@Slf4j
@Component
public class C2CClientWithdrawMsgHandler {

    @org.springframework.beans.factory.annotation.Autowired(required = false)
    private ImC2CMsgRecordService imC2CMsgRecordService;
    @Resource
    private GrpcMessageService grpcMessageService;


    /**
     * 接收方响应的 ack消息
     *
     * @param ao
     */
    public void clientWithdrawMsgDeal(C2CWithdrawMsgAO ao) {
        //1. 更新消息状态为：未读/已读
        boolean updateResult = true;
        if (imC2CMsgRecordService != null) {
            try {
                updateResult = imC2CMsgRecordService.updateC2CMsgWithdrawStatus(ao);
            } catch (com.xzll.business.exception.WithdrawRejectedException e) {
                // SEC-18 纵深(3c)：归属/时间窗校验拒绝为终态——正常 ack（记 warn 不重试、不推送），防毒消息循环
                log.warn("【SEC-18 纵深】消费端拒绝撤回 - msgId: {}, fromUserId: {}, 原因: {}",
                        ao.getMsgId(), ao.getFromUserId(), e.getMessage());
                return;
            }
        } else {
            log.warn("HBase服务未启用，跳过更新撤回状态，注意此举仅适用于开发环境");
        }
        // ch08批B1(R01)：持久化失败必须抛异常转 MQ 重试，禁止静默 CONSUME_SUCCESS 丢撤回状态
        if (!updateResult) {
            throw new com.xzll.business.exception.MsgPersistFailedException(
                    "撤回状态更新失败 - msgId: " + ao.getMsgId() + ", fromUserId: " + ao.getFromUserId());
        }
        //2. 撤回消息发送至接收方（优化后：string->fixed64，删除chatId）
        if (updateResult) {
            com.xzll.grpc.WithdrawPush withdrawPush = com.xzll.grpc.WithdrawPush.newBuilder()
                    .setMsgId(ProtoConverterUtil.snowflakeStringToLong(ao.getMsgId())) // string -> fixed64
                    // chatId已从proto删除
                    .setFromUserId(ProtoConverterUtil.snowflakeStringToLong(ao.getFromUserId())) // string -> fixed64
                    .setToUserId(ProtoConverterUtil.snowflakeStringToLong(ao.getToUserId())) // string -> fixed64
                    .build();
            // 使用gRPC发送撤回 - 异步方式
            CompletableFuture<Boolean> future = grpcMessageService.sendWithdrawMsg(withdrawPush);
            future.whenComplete((success, throwable) -> {
                if (throwable != null) {
                    log.error("gRPC发送撤回消息失败: {}", throwable.getMessage(), throwable);
                } else {
                    log.debug("发送撤回消息至接收方结果: success={}", success);
                }
            });
        }
    }

}
