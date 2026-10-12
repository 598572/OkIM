package com.xzll.business.handler;

import cn.hutool.json.JSONUtil;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.service.ImGroupMsgRecordService;
import com.xzll.business.service.ImGroupMsgReadWatermarkService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupReadReceiptPushAO;
import com.xzll.common.rocketmq.ClusterEvent;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.util.List;

/**
 * 群消息已读状态处理器（feat-group-read-count）。
 * 消费 GROUP_READ_RECEIPT MQ 事件后，upsert 群成员已读水位线（im-business 侧落库）。
 * A1 实时已读：落库后计算被覆盖消息作者，发 cluster 事件让 im-connect 推送。
 *
 * 链路：im-connect ReadReceiptProtoStrategyImpl(chatType=2) → GroupMsgProvider.sendGroupReadReceiptEvent
 *      → GroupMsgEventConsumer(case GROUP_READ_RECEIPT) → 本 handler → ImGroupMsgReadWatermarkService.upsertWatermark
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class GroupMsgReadStatusHandler {

    /**
     * 单次已读可通知的作者数上限：超过则跳过实时推送，由重进会话的历史刷新兜底，
     * 防止病态场景（如全群 500 人各自发言后互相读）造成 M×N fan-out。
     */
    private static final int MAX_NOTIFY_SENDERS = 100;

    private final ImGroupMsgReadWatermarkService readWatermarkService;

    private final ImGroupMsgRecordService imGroupMsgRecordService;

    private final RocketMqProducerWrap rocketMqProducerWrap;

    /**
     * 处理群已读回执：更新阅读者的已读水位线。
     *
     * @param groupId       群ID（ReadReceiptAO.toUserId）
     * @param userId        阅读者ID（ReadReceiptAO.fromUserId）
     * @param lastReadMsgId 已读到的最后一条消息 msgId（雪花ID）
     */
    public void handleReadStatus(String groupId, String userId, long lastReadMsgId) {
        log.info("处理群已读回执 - groupId:{}, userId:{}, lastReadMsgId:{}", groupId, userId, lastReadMsgId);
        // 走查12项#8 防御：客户端会把「本地系统提示」（全员禁言开关/群公告更新等，
        // fromUserId=0、仅存客户端不落服务端）当普通消息上报已读，且不同 worker 的
        // 雪花 id 不保序——一旦虚高 id 入水位线，$max 语义会让它永久覆盖后续真实
        // 消息，把没读的人误判成已读。水位线只认服务端真实存在且非系统(9)的消息。
        ImGroupMsgRecordMongo anchor = imGroupMsgRecordService.getGroupMessageByMsgId(
                "100-2-" + groupId, String.valueOf(lastReadMsgId));
        if (anchor == null || (anchor.getMsgFormat() != null && anchor.getMsgFormat() == 9)) {
            log.warn("群已读回执 msgId 不存在或为系统消息，拒绝写入水位线 - groupId:{}, userId:{}, lastReadMsgId:{}",
                    groupId, userId, lastReadMsgId);
            return;
        }
        readWatermarkService.upsertWatermark(groupId, userId, lastReadMsgId);

        // A1 实时已读：被覆盖消息的作者（排除 reader 与系统消息作者）
        List<String> senderIds = imGroupMsgRecordService.findCoveredSenders(groupId, lastReadMsgId, userId);
        if (senderIds == null || senderIds.isEmpty()) {
            return;
        }
        if (senderIds.size() > MAX_NOTIFY_SENDERS) {
            log.warn("群已读被覆盖作者数 {} 超过上限 {}，跳过实时推送(重进会话兜底) - groupId:{}",
                    senderIds.size(), MAX_NOTIFY_SENDERS, groupId);
            return;
        }
        try {
            GroupReadReceiptPushAO pushAO = new GroupReadReceiptPushAO()
                    .setGroupId(groupId)
                    .setReaderUserId(userId)
                    .setLastReadMsgId(String.valueOf(lastReadMsgId))
                    .setSenderUserIds(senderIds);
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(pushAO));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_READ_RECEIPT_PUSH);
            rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, clusterEvent, groupId);
            log.info("群已读回执推送事件已发送 - groupId:{}, reader:{}, senders:{}",
                    groupId, userId, senderIds);
        } catch (Exception e) {
            log.error("群已读回执推送事件发送失败(不影响水位线) - groupId:{}", groupId, e);
        }
    }
}
