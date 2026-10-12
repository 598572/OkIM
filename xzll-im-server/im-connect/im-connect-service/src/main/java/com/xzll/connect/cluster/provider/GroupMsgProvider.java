package com.xzll.connect.cluster.provider;


import cn.hutool.json.JSONUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupAckMsgAO;
import com.xzll.common.pojo.request.GroupOffLineMsgAO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.pojo.request.GroupWithdrawMsgAO;
import com.xzll.common.pojo.request.ReadReceiptAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.connect.cluster.mq.RocketMqProducerWrap;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;

/**
 * @Author: hzz
 * @Date: 2026-02-04
 * @Description: 群聊消息 MQ 提供者（发送MQ消息）
 */
@Slf4j
@Component
public class GroupMsgProvider {

    private static final String GROUP_TOPIC = ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC;
    private static final String TAG = "[群聊消息MQ提供者]_";

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    /**
     * 发送群聊消息到 MQ（广播模式）
     *
     * @param dto 群消息 AO
     * @return 发送结果
     */
    // ch08 批 F（受理响应先行）：MQ 发送异步任务池——校验通过即回受理 ACK，
    // MQ 投递转本池执行（有界队列 + CallerRuns 背压；失败有界重试 3 次退避，
    // 仍失败 ERROR+计数——消息本体依赖客户端离线拉取兜底的语义不变）。
    private static final java.util.concurrent.ThreadPoolExecutor GROUP_MQ_ASYNC_EXECUTOR =
        new java.util.concurrent.ThreadPoolExecutor(
            8, 8, 60L, java.util.concurrent.TimeUnit.SECONDS,
            new java.util.concurrent.LinkedBlockingQueue<>(5000),
            r -> {
                Thread t = new Thread(r, "group-mq-async");
                t.setDaemon(true);
                return t;
            },
            new java.util.concurrent.ThreadPoolExecutor.CallerRunsPolicy());

    /**
     * ch08 批 F（受理响应先行）：异步发送群消息——调用方在校验通过后立即回受理 ACK，
     * 本方法在线程池中同步发送 MQ（3 次退避重试，仍失败 ERROR+计数）。
     * 多实例安全：MQ 同步发送本就实例无关。
     */
    public void sendGroupMsgAsync(GroupSendMsgAO dto) {
        GROUP_MQ_ASYNC_EXECUTOR.execute(() -> {
            boolean done = false;
            for (int attempt = 1; attempt <= 3 && !done; attempt++) {
                try {
                    done = sendGroupMsg(dto);
                } catch (Exception e) {
                    log.error("{}[异步发送] 异常 - groupId:{}, msgId:{}, attempt:{}", TAG, dto.getGroupId(), dto.getMsgId(), attempt, e);
                }
                if (!done && attempt < 3) {
                    try {
                        Thread.sleep(100L * attempt);
                    } catch (InterruptedException ie) {
                        Thread.currentThread().interrupt();
                        break;
                    }
                }
            }
            if (!done) {
                com.xzll.connect.metrics.GroupPushMetrics.groupMqAsyncFail.inc();
                log.error("{}[异步发送] 3 次仍失败（客户端拉取兜底） - groupId:{}, msgId:{}",
                    TAG, dto.getGroupId(), dto.getMsgId());
            }
        });
    }

    public boolean sendGroupMsg(GroupSendMsgAO dto) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);
            result = rocketMqProducerWrap.sendClusterEvent(GROUP_TOPIC, clusterEvent, dto.getMsgId());
            log.info("{}往MQ发送群聊消息结果 - groupId:{}, msgId:{}, result:{}",
                TAG, dto.getGroupId(), dto.getMsgId(), result);
        } catch (Exception e) {
            log.error("{}往MQ发送群聊消息失败 - groupId:{}, msgId:{}",
                TAG, dto.getGroupId(), dto.getMsgId(), e);
        }
        return result;
    }

    /**
     * 往MQ发送群离线消息（用于更新消息状态）
     * P1-4: 方法名统一为 sendGroupOffLineMsg，与其他方法命名一致
     *
     * @param dto 离线消息 AO
     * @return 发送结果
     */
    public boolean sendGroupOffLineMsg(GroupOffLineMsgAO dto) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_OFF_LINE_MSG);
            result = rocketMqProducerWrap.sendClusterEvent(GROUP_TOPIC, clusterEvent, dto.getMsgId());
            log.info("{}往MQ发送群离线消息结果 - groupId:{}, msgId:{}, result:{}",
                TAG, dto.getGroupId(), dto.getMsgId(), result);
        } catch (Exception e) {
            log.error("{}往MQ发送群离线消息失败 - groupId:{}, msgId:{}",
                TAG, dto.getGroupId(), dto.getMsgId(), e);
        }
        return result;
    }

    /**
     * 往MQ发送群消息ACK确认（广播模式，通知各服务推送ACK状态更新）
     *
     * @param dto 群ACK消息 AO
     * @return 发送结果
     */
    public boolean sendGroupAckMsg(GroupAckMsgAO dto) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_ACK_MSG);
            result = rocketMqProducerWrap.sendClusterEvent(GROUP_TOPIC, clusterEvent, dto.getMsgId());
            log.info("{}往MQ发送群ACK消息结果 - groupId:{}, msgId:{}, userId:{}, result:{}",
                TAG, dto.getGroupId(), dto.getMsgId(), dto.getUserId(), result);
        } catch (Exception e) {
            log.error("{}往MQ发送群ACK消息失败 - groupId:{}, msgId:{}, userId:{}",
                TAG, dto.getGroupId(), dto.getMsgId(), dto.getUserId(), e);
        }
        return result;
    }

    /**
     * 往MQ发送群消息撤回（广播模式，通知各服务推送撤回通知给群成员）
     *
     * @param dto 群撤回消息 AO
     * @return 发送结果
     */
    public boolean sendGroupWithdrawMsg(GroupWithdrawMsgAO dto) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_WITHDRAW_MSG);
            result = rocketMqProducerWrap.sendClusterEvent(GROUP_TOPIC, clusterEvent, dto.getMsgId());
            log.info("{}往MQ发送群撤回消息结果 - groupId:{}, msgId:{}, fromUserId:{}, result:{}",
                TAG, dto.getGroupId(), dto.getMsgId(), dto.getFromUserId(), result);
        } catch (Exception e) {
            log.error("{}往MQ发送群撤回消息失败 - groupId:{}, msgId:{}, fromUserId:{}",
                TAG, dto.getGroupId(), dto.getMsgId(), dto.getFromUserId(), e);
        }
        return result;
    }

    /**
     * 往MQ发送群@成员通知（广播模式，通知各服务给被@的在线成员推送特殊通知）
     *
     * @param groupId        群ID
     * @param msgId          消息ID
     * @param fromUserId     发送者ID
     * @param mentionedUserIds 被@的用户ID列表，逗号分隔
     * @return 发送结果
     */
    public boolean sendGroupMentionMsg(String groupId, String msgId, String fromUserId, String mentionedUserIds) {
        boolean result = false;
        try {
            GroupSendMsgAO dto = new GroupSendMsgAO();
            dto.setGroupId(groupId);
            dto.setMsgId(msgId);
            dto.setFromUserId(fromUserId);
            dto.setMsgContent("mentionedUserIds:" + mentionedUserIds);

            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_MENTION_MSG);
            result = rocketMqProducerWrap.sendClusterEvent(GROUP_TOPIC, clusterEvent, msgId);
            log.info("{}往MQ发送群@成员通知结果 - groupId:{}, msgId:{}, mentionedUserIds:{}, result:{}",
                TAG, groupId, msgId, mentionedUserIds, result);
        } catch (Exception e) {
            log.error("{}往MQ发送群@成员通知失败 - groupId:{}, msgId:{}",
                TAG, groupId, msgId, e);
        }
        return result;
    }

    /**
     * 往MQ发送群已读回执事件（feat-group-read-count）。
     * im-business 消费后 upsert 群成员已读水位线（im_group_member_read_watermark）。
     *
     * @param dto 已读回执 AO（toUserId=groupId, fromUserId=阅读者, lastReadMsgId=已读水位线, chatType=2）
     * @return 发送结果
     */
    public boolean sendGroupReadReceiptEvent(ReadReceiptAO dto) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_READ_RECEIPT);
            result = rocketMqProducerWrap.sendClusterEvent(GROUP_TOPIC, clusterEvent, dto.getChatId());
            log.info("{}往MQ发送群已读回执事件结果 - groupId:{}, userId:{}, lastReadMsgId:{}, result:{}",
                TAG, dto.getToUserId(), dto.getFromUserId(), dto.getLastReadMsgId(), result);
        } catch (Exception e) {
            log.error("{}往MQ发送群已读回执事件失败 - groupId:{}, userId:{}",
                TAG, dto.getToUserId(), dto.getFromUserId(), e);
        }
        return result;
    }
}
