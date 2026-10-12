package com.xzll.business.service;

import com.mongodb.client.result.UpdateResult;
import cn.hutool.json.JSONUtil;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: C2C消息撤回服务
 *
 * 核心职责：
 * 1. 从MongoDB查询消息，验证发送者身份
 * 2. 校验消息发送时间是否在2分钟以内
 * 3. 更新消息状态为撤回（msgStatus=5, withdrawFlag=1）
 * 4. 通过RocketMQ广播撤回通知给对方
 */
@Slf4j
@Service
public class MessageWithdrawService {

    private static final String TAG = "[C2C消息撤回服务]_";

    /**
     * 撤回时间限制：2分钟（毫秒）
     */
    private static final long WITHDRAW_TIME_LIMIT_MS = 2 * 60 * 1000L;

    @Resource
    private MongoTemplate mongoTemplate;

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Resource
    private AssistantIndexEventPublisher assistantIndexEventPublisher;

    // ch08批B4(R13)：撤回通知广播失败补偿
    @org.springframework.beans.factory.annotation.Autowired(required = false)
    private com.xzll.business.cluster.mq.DataSyncCompensationService dataSyncCompensationService;

    /**
     * 撤回C2C消息
     *
     * @param chatId 会话ID
     * @param msgId  消息ID
     * @param userId 当前操作用户ID
     * @return true-撤回成功, false-撤回失败
     */
    public boolean withdrawMessage(String chatId, String msgId, String userId) {
        log.info("{}收到撤回请求 - chatId:{}, msgId:{}, userId:{}", TAG, chatId, msgId, userId);

        try {
            // 1. 从MongoDB查询消息
            String docId = chatId + "_" + msgId;
            Query query = new Query(Criteria.where("_id").is(docId));
            ImC2CMsgRecordMongo msgRecord = mongoTemplate.findOne(query, ImC2CMsgRecordMongo.class);

            if (msgRecord == null) {
                log.warn("{}消息不存在 - docId:{}", TAG, docId);
                return false;
            }

            // 2. 验证发送者是当前用户
            if (!userId.equals(msgRecord.getFromUserId())) {
                log.warn("{}无权撤回此消息 - userId:{}, fromUserId:{}", TAG, userId, msgRecord.getFromUserId());
                return false;
            }

            // 3. 校验消息是否已经撤回
            if (msgRecord.getWithdrawFlag() != null && msgRecord.getWithdrawFlag() == 1) {
                log.warn("{}消息已被撤回 - msgId:{}", TAG, msgId);
                return false;
            }

            // 4. 验证发送时间 < 2分钟
            long msgCreateTime = msgRecord.getMsgCreateTime() != null ? msgRecord.getMsgCreateTime() : 0L;
            long elapsed = System.currentTimeMillis() - msgCreateTime;
            if (msgCreateTime > 0 && elapsed > WITHDRAW_TIME_LIMIT_MS) {
                log.warn("{}消息超过2分钟不可撤回 - msgId:{}, elapsed:{}ms", TAG, msgId, elapsed);
                return false;
            }

            // 5. 更新消息状态为撤回（msgStatus=5, withdrawFlag=1）
            // 原子CAS：在update条件中增加 withdrawFlag != 1，防止并发撤回竞态
            Update update = new Update();
            update.set("msgStatus", 5);       // 5=撤回
            update.set("withdrawFlag", 1);    // 1=已撤回
            update.set("updateTime", new java.util.Date());

            // CAS条件：_id匹配 AND withdrawFlag != 1（未被撤回）
            Query casQuery = new Query(Criteria.where("_id").is(docId)
                    .and("withdrawFlag").ne(1));
            UpdateResult updateResult = mongoTemplate.updateFirst(casQuery, update, ImC2CMsgRecordMongo.class);

            if (updateResult.getModifiedCount() == 0) {
                log.warn("{}消息已被撤回或不存在，CAS更新失败 - msgId:{}", TAG, msgId);
                return false;
            }
            log.info("{}消息状态已更新为撤回 - msgId:{}", TAG, msgId);

            // 第12章 CH12-B：撤回后索引失效（墓碑；发布器内部兜底，不阻断撤回主流程）
            assistantIndexEventPublisher.publishInvalidate(chatId, "C2C", msgId,
                    msgRecord.getMsgCreateTime());

            // 6. 通过MQ广播撤回通知给对方
            C2CWithdrawMsgAO withdrawAO = new C2CWithdrawMsgAO();
            withdrawAO.setMsgId(msgId);
            withdrawAO.setChatId(chatId);
            withdrawAO.setFromUserId(msgRecord.getFromUserId());
            withdrawAO.setToUserId(msgRecord.getToUserId());
            withdrawAO.setWithdrawFlag(1);

            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(withdrawAO));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_WITHDRAW_MSG);

            boolean sendResult = rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, clusterEvent, msgId);

            if (!sendResult) {
                log.error("{}MQ广播撤回通知失败 - msgId:{}", TAG, msgId);
                // ch08批B4(R13)："后续补偿"落地——落补偿表由定时任务重发（撤回状态已更新不受影响）
                if (dataSyncCompensationService != null) {
                    dataSyncCompensationService.recordFailure(
                        java.util.UUID.randomUUID().toString(),
                        clusterEvent.getClusterEventType(),
                        ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC,
                        msgId,
                        clusterEvent.getData(),
                        "撤回通知MQ广播失败");
                }
            } else {
                log.info("{}MQ广播撤回通知成功 - msgId:{}", TAG, msgId);
            }

            return true;

        } catch (Exception e) {
            log.error("{}撤回消息异常 - chatId:{}, msgId:{}", TAG, chatId, msgId, e);
            return false;
        }
    }
}
