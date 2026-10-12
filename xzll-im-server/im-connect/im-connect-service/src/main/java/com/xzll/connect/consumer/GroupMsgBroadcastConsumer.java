package com.xzll.connect.consumer;

import cn.hutool.json.JSONUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupAckMsgAO;
import com.xzll.common.pojo.request.GroupOffLineMsgAO;
import com.xzll.common.pojo.request.GroupReadReceiptPushAO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.pojo.request.GroupWithdrawMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.connect.config.RocketMqConfig;
import com.xzll.connect.metrics.GroupPushMetrics;
import com.xzll.connect.netty.channel.LocalChannelManager;
import com.xzll.connect.service.ChatListService;
import com.xzll.connect.service.GroupServerMemberService;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.apache.rocketmq.client.consumer.DefaultMQPushConsumer;
import org.apache.rocketmq.client.consumer.listener.ConsumeConcurrentlyContext;
import org.apache.rocketmq.client.consumer.listener.ConsumeConcurrentlyStatus;
import org.apache.rocketmq.client.consumer.listener.MessageListenerConcurrently;
import org.apache.rocketmq.client.exception.MQClientException;
import org.apache.rocketmq.common.consumer.ConsumeFromWhere;
import org.apache.rocketmq.common.message.MessageExt;
import org.apache.rocketmq.remoting.protocol.heartbeat.MessageModel;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.GroupMsgPush;
import com.xzll.grpc.ReadReceiptPush;
import com.xzll.grpc.GroupWithdrawPush;
import com.xzll.grpc.ReplyInfo;
import com.xzll.grpc.MsgType;
import com.xzll.grpc.CallPush;
import com.xzll.grpc.CallEndReq;
import com.xzll.common.constant.ProtoResponseCode;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * @Author: hzz
 * @Date: 2026-02-04
 * @Description: 群聊消息广播消费者（MQ广播方案核心组件 - Hash分片优化版）
 *
 * 核心职责：
 * 1. 消费RocketMQ消息（每台服务器都会收到相同的消息）
 * 2. 根据clusterEventType分发不同类型事件
 * 3. GROUP_SEND_MSG(100) → 查询本地在线成员→WebSocket推送
 * 4. GROUP_OFF_LINE_MSG(110) → 群离线消息处理（委托给GroupOffLineMsgHandler）
 * 5. GROUP_ACK_MSG(120) → 群ACK处理
 * 6. GROUP_WITHDRAW_MSG(130) → 群撤回处理
 *
 * 性能优化（Hash分片）：
 * - Redis Hash预计算分片信息
 * - 查询O(1)：HGET直接获取目标成员
 * - 零计算开销：无需retainAll交集运算
 * - 零本地内存：完全依赖Redis
 * - 适合大规模场景：单台50万在线用户
 */
@Slf4j
@Component
public class GroupMsgBroadcastConsumer implements InitializingBean {

    private static final String TAG = "[群聊消息广播消费者]_";
    private static final String GROUP_TOPIC = ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC;
    private static final String CONSUMER_GROUP = "GROUP_MSG_BROADCAST_CONSUMER";

    // 事件类型常量引用 ImConstant.ClusterEventTypeConstant（已删除重复定义）

    @Resource
    private LocalChannelManager localChannelManager;
    @Resource
    private RocketMqConfig rocketMqConfig;
    @Resource
    private GroupServerMemberService groupServerMemberService;
    @Resource
    private ChatListService chatListService;
    @Resource
    private com.xzll.connect.service.ChatListAggregator chatListAggregator;

    private DefaultMQPushConsumer consumer;

    @Override
    public void afterPropertiesSet() throws MQClientException {
        // 初始化消费者
        consumer = new DefaultMQPushConsumer(CONSUMER_GROUP);

        // 从Nacos配置中心读取NameServer地址
        consumer.setNamesrvAddr(rocketMqConfig.getServerAddr());
        log.info("{}从配置中心读取NameServer地址: {}", TAG, rocketMqConfig.getServerAddr());

        // 使用配置中心的消费者配置
        RocketMqConfig.ConsumerConfig consumerConfig = rocketMqConfig.getConsumer();
        if (consumerConfig != null) {
            consumer.setConsumeThreadMin(consumerConfig.getConsumeThreadMin());
            consumer.setConsumeThreadMax(consumerConfig.getConsumeThreadMax());
            consumer.setMaxReconsumeTimes(consumerConfig.getMaxReconsumeTimes());
            consumer.setConsumeMessageBatchMaxSize(consumerConfig.getConsumeMessageBatchMaxSize());
            consumer.setConsumeTimeout(consumerConfig.getConsumeTimeout());
            log.info("{}应用消费者配置: threadMin={}, threadMax={}, maxReconsumeTimes={}",
                TAG,
                consumerConfig.getConsumeThreadMin(),
                consumerConfig.getConsumeThreadMax(),
                consumerConfig.getMaxReconsumeTimes()
            );
        }

        // 设置消费起始位置
        consumer.setConsumeFromWhere(ConsumeFromWhere.CONSUME_FROM_LAST_OFFSET);

        // 广播模式：每个im-connect实例都收到每条消息，各自推送给本地在线用户
        consumer.setMessageModel(MessageModel.BROADCASTING);

        // 订阅Topic，订阅所有Tag
        consumer.subscribe(GROUP_TOPIC, "*");

        // 注册消息监听器
        consumer.registerMessageListener(new MessageListenerConcurrently() {
            @Override
            public ConsumeConcurrentlyStatus consumeMessage(
                List<MessageExt> msgs,
                ConsumeConcurrentlyContext context) {

                for (MessageExt msg : msgs) {
                    String messageJson = null;
                    try {
                        // 解析消息
                        messageJson = new String(msg.getBody(), "UTF-8");
                        log.debug("{}接收到群聊消息 - msgId:{}, queueId:{}, offset:{}",
                            TAG, msg.getMsgId(), msg.getQueueId(), msg.getQueueOffset());

                        // 处理消息
                        processMessage(messageJson);

                    } catch (Exception e) {
                        // ch08批B3：广播消费模式（BROADCASTING）下 broker 不建重试队列，
                        // RECONSUME_LATER 只是本进程内短暂重投、超时后本地 offset 照样前移（等于丢弃）。
                        // 改为进程内有界重试（3 次退避）；仍失败则 ERROR 记录并继续消费——
                        // 消息本体已由 business 落库，客户端上线拉取兜底，不阻塞队列。
                        boolean done = false;
                        for (int attempt = 1; attempt <= 3 && !done; attempt++) {
                            try {
                                Thread.sleep(200L * attempt);
                                processMessage(messageJson);
                                done = true;
                            } catch (InterruptedException ie) {
                                Thread.currentThread().interrupt();
                                break;
                            } catch (Exception retryEx) {
                                log.warn("{}处理消息第{}次重试失败 - msgId:{}, error: {}",
                                    TAG, attempt, msg.getMsgId(), retryEx.getMessage());
                            }
                        }
                        if (!done) {
                            log.error("{}广播消息进程内重试{}次仍失败（business已落库，客户端拉取兜底） - msgId:{}",
                                TAG, 3, msg.getMsgId(), e);
                        }
                    }
                }

                // 消费成功
                return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
            }
        });

        // 启动消费者
        consumer.start();
        log.info("{}群聊消息广播消费者启动成功 - topic:{}, group:{}, namesrv:{}",
            TAG, GROUP_TOPIC, CONSUMER_GROUP, rocketMqConfig.getServerAddr());
    }

    /**
     * 处理群聊消息 - 根据clusterEventType分发到不同处理器
     */
    private void processMessage(String messageJson) {
        long startTime = System.currentTimeMillis();

        try {
            // 1. 解析ClusterEvent包装
            ClusterEvent clusterEvent = JSONUtil.toBean(messageJson, ClusterEvent.class);
            Integer eventType = clusterEvent.getClusterEventType();
            log.debug("{}【步骤1-解析ClusterEvent成功】eventType:{}, dataLength:{}",
                TAG, eventType,
                clusterEvent.getData() != null ? clusterEvent.getData().length() : 0);

            // 2. 根据clusterEventType分支处理
            if (eventType == null) {
                log.error("{}clusterEventType为空，跳过处理 - messageJson:{}", TAG, messageJson);
                return;
            }

            switch (eventType) {
                case ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG:
                    handleGroupSendMsg(clusterEvent.getData(), startTime);
                    break;
                case ImConstant.ClusterEventTypeConstant.GROUP_OFF_LINE_MSG:
                    handleGroupOffLineMsg(clusterEvent.getData());
                    break;
                case ImConstant.ClusterEventTypeConstant.GROUP_ACK_MSG:
                    handleGroupAckMsg(clusterEvent.getData());
                    break;
                case ImConstant.ClusterEventTypeConstant.GROUP_WITHDRAW_MSG:
                    handleGroupWithdrawMsg(clusterEvent.getData());
                    break;
                case ImConstant.ClusterEventTypeConstant.GROUP_MENTION_MSG:
                    handleGroupMentionMsg(clusterEvent.getData());
                    break;
                case ImConstant.ClusterEventTypeConstant.GROUP_READ_RECEIPT_PUSH:
                    handleGroupReadReceiptPush(clusterEvent.getData());
                    break;
                case ImConstant.ClusterEventTypeConstant.GROUP_CALL_INVITE:
                // 171 GROUP_CALL_MEMBER_JOIN / 172 GROUP_CALL_MEMBER_LEAVE 首版不广播：
                // 成员进出画面由 LiveKit Participant 事件驱动（design D1 首版决策，
                // 信令用 CALL_PUSH type 下推会被客户端误当来电弹页）。常量保留预留。
                case ImConstant.ClusterEventTypeConstant.GROUP_CALL_END:
                    handleGroupCallSignal(clusterEvent.getData(), eventType);
                    break;
                default:
                    log.warn("{}未知的clusterEventType:{}，跳过处理", TAG, eventType);
            }

        } catch (Exception e) {
            log.error("{}处理群聊消息广播失败 - messageJson:{}", TAG, messageJson, e);
        }
    }

    // ==================== 事件处理器 ====================

    /**
     * 处理 GROUP_SEND_MSG(100) - 群消息发送事件
     * 查询本地在线成员，WebSocket推送给在线成员
     */
    private void handleGroupSendMsg(String data, long startTime) {
        // ch08 批 F（群聊 P0 优化）重构：
        // 旧实现 = 两次全成员串行遍历（先逐成员 Redis Lua 会话更新阻塞 ~1s，再逐成员推送），
        //          单条群消息处理 P50=965ms@200人，消费能力被 Lua RTT 打死（压测送达率仅 64%→11.8%）。
        // 新实现 = 单次分片查找 + 推送先行（内存写，微秒级）+ 会话列表 RBatch 一次往返提交 + 埋点全量。
        GroupSendMsgAO packet = JSONUtil.toBean(data, GroupSendMsgAO.class);
        if (log.isDebugEnabled()) {
            log.debug("{}【GROUP_SEND_MSG-解析成功】msgId:{}, groupId:{}, fromUserId:{}",
                TAG, packet.getMsgId(), packet.getGroupId(), packet.getFromUserId());
        }

        // 1. 单次分片查找（内部带 1s 本地缓存，多实例各自持有本机分片）
        Set<String> localOnlineMembers = groupServerMemberService.getLocalGroupMembers(packet.getGroupId());
        if (localOnlineMembers == null || localOnlineMembers.isEmpty()) {
            // 自愈：群可能刚创建，分片映射尚未建立，扫描本地在线用户重建映射
            log.info("{}【GROUP_SEND_MSG-触发自愈】分片映射为空，尝试重建 - groupId:{}", TAG, packet.getGroupId());
            localOnlineMembers = groupServerMemberService.rebuildLocalGroupMembers(packet.getGroupId());
        }
        if (localOnlineMembers == null || localOnlineMembers.isEmpty()) {
            log.debug("{}【GROUP_SEND_MSG-本地无成员】本地无在线成员 - groupId:{}", TAG, packet.getGroupId());
            GroupPushMetrics.groupPushBroadcastCost.observe(System.currentTimeMillis() - startTime);
            return;
        }

        // 2. 会话列表 chatId 兜底
        String chatId = packet.getChatId();
        if (chatId == null || chatId.isEmpty()) {
            chatId = ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE,
                Long.parseLong(packet.getGroupId()));
        }

        // 3. 推送先行 + 收集需要会话列表更新的成员（跳过发送者，发送者不计未读；
        //    但回显仍推给发送者——发送者本地 msgId 依赖回显回填 feat-group-read-count-refresh）
        // ch08 批 F（P0）：帧内容对所有接收者完全相同 → 构建序列化一次，
        // 各通道写 duplicate() 视图（消除 N×protobuf 构建+序列化+拷贝，GC 压力 ÷N）。
        long pushStart = System.currentTimeMillis();
        ByteBuf sharedFrame = buildSharedPushFrame(packet);
        java.util.List<String> chatListTargets = new ArrayList<>(localOnlineMembers.size());
        int successCount = 0;
        int failCount = 0;
        for (String userId : localOnlineMembers) {
            Channel channel = localChannelManager.getChannelByUserId(userId);
            if (channel != null && channel.isActive()) {
                pushToChannel(channel, sharedFrame.duplicate());
                successCount++;
            } else {
                // 通道失效：推送丢失（客户端离线拉取兜底），但未读/摘要仍须更新（旧语义保持）
                GroupPushMetrics.groupPushFrames.labels("no_channel").inc();
                failCount++;
            }
            if (!userId.equals(packet.getFromUserId())) {
                chatListTargets.add(userId);
            }
        }
        sharedFrame.release();
        GroupPushMetrics.groupPushFrames.labels("ok").inc(successCount);
        GroupPushMetrics.groupPushFrames.labels("inactive").inc(
            Math.max(0, failCount - (localOnlineMembers.size() - successCount)));

        // 4. 会话列表批量更新：ch08 S2 写聚合（200ms 窗口合并增量，Redis 写次数 ÷10-50）
        long pushDone = System.currentTimeMillis();
        int updated = chatListAggregator.submitGroupUpdate(
            chatId, packet.getMsgId(), packet.getFromUserId(), packet.getMsgCreateTime(), chatListTargets);
        long chatListDone = System.currentTimeMillis();

        long totalCost = System.currentTimeMillis() - startTime;
        GroupPushMetrics.groupPushBroadcastCost.observe(totalCost);
        // 高吞吐下 INFO 日志会打爆异步队列（丢日志+IO 抢占）：慢广播才打全量，正常走计数器
        if (totalCost > 200) {
            log.warn("{}【GROUP_SEND_MSG-慢广播】groupId:{}, msgId:{}, members:{}, success:{}, fail:{}, chatList:{}, pushLoop:{}ms, chatListEval:{}ms, totalCost:{}ms",
                TAG, packet.getGroupId(), packet.getMsgId(), localOnlineMembers.size(),
                successCount, failCount, updated, pushDone - startTime, chatListDone - pushDone, totalCost);
        } else if (log.isDebugEnabled()) {
            log.debug("{}【GROUP_SEND_MSG-推送完成】groupId:{}, msgId:{}, members:{}, success:{}, fail:{}, chatList:{}, totalCost:{}ms",
                TAG, packet.getGroupId(), packet.getMsgId(), localOnlineMembers.size(),
                successCount, failCount, updated, totalCost);
        }
    }


    /**
     * 处理 GROUP_OFF_LINE_MSG(110) - 群离线消息事件
     * 注意：实际业务逻辑（MongoDB更新、Redis更新、MobPush推送）由business模块的GroupOffLineMsgHandler处理
     * 此处仅做日志记录和事件分发确认
     */
    private void handleGroupOffLineMsg(String data) {
        GroupOffLineMsgAO offLineMsgAO = JSONUtil.toBean(data, GroupOffLineMsgAO.class);
        log.info("{}【GROUP_OFF_LINE_MSG】收到群离线消息事件 - msgId:{}, groupId:{}, toUserId:{}",
            TAG, offLineMsgAO.getMsgId(), offLineMsgAO.getGroupId(), offLineMsgAO.getToUserId());

        // 离线消息处理由business模块完成（MongoDB更新+MobPush推送）
        // connect模块仅负责在线推送，离线消息事件不在此处理
        // 如果connect模块需要做本地通知（如用户刚好上线），可在此扩展
        log.debug("{}【GROUP_OFF_LINE_MSG】群离线消息事件已记录，由business模块处理推送 - msgId:{}",
            TAG, offLineMsgAO.getMsgId());
    }

    /**
     * 处理 GROUP_ACK_MSG(120) - 群消息ACK事件
     * 向消息发送者推送已读人数变更通知
     */
    private void handleGroupAckMsg(String data) {
        GroupAckMsgAO ackMsgAO = JSONUtil.toBean(data, GroupAckMsgAO.class);
        if (log.isDebugEnabled()) {
            log.debug("{}【GROUP_ACK_MSG】收到群ACK事件 - msgId:{}, groupId:{}, userId:{}, status:{}",
                TAG, ackMsgAO.getMsgId(), ackMsgAO.getGroupId(), ackMsgAO.getUserId(), ackMsgAO.getMsgStatus());
        }

        // status=4 表示已读，清除该用户在此群聊的未读计数
        if (ackMsgAO.getMsgStatus() != null && ackMsgAO.getMsgStatus() == 4
            && ackMsgAO.getUserId() != null && ackMsgAO.getChatId() != null) {
            try {
                chatListService.clearUnreadCount(ackMsgAO.getUserId(), ackMsgAO.getChatId());
                log.info("{}【GROUP_ACK_MSG】已清除群聊未读 - userId:{}, chatId:{}", TAG, ackMsgAO.getUserId(), ackMsgAO.getChatId());
            } catch (Exception e) {
                log.error("{}【GROUP_ACK_MSG】清除群聊未读异常 - userId:{}, chatId:{}", TAG, ackMsgAO.getUserId(), ackMsgAO.getChatId(), e);
            }
        }

        try {
            // 构建ACK推送proto（复用ClientAckPush结构，或使用通用通知）
            // 此处使用ImProtoResponse封装简单的已读通知
            com.xzll.grpc.ClientAckPush ackPush = com.xzll.grpc.ClientAckPush.newBuilder()
                .setMsgId(com.xzll.common.util.ProtoConverterUtil.snowflakeStringToLong(ackMsgAO.getMsgId()))
                .setMsgReceivedStatus(ackMsgAO.getMsgStatus() != null ? ackMsgAO.getMsgStatus() : 4) // 4=已读
                .setReceiveTime(System.currentTimeMillis())
                .build();

            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.GROUP_ACK)
                .setPayload(com.google.protobuf.ByteString.copyFrom(ackPush.toByteArray()))
                .setCode(ProtoResponseCode.SUCCESS)
                .build();

            byte[] responseBytes = response.toByteArray();

            // 向发送者推送（通过chatId查询发送者userId，此处简化处理：推送通知给在线的群成员）
            // 实际场景中，应该只推送给消息原始发送者
            // TODO: 需要从消息记录中获取原始发送者userId，此处暂时跳过推送（等待Repository支持）
            log.info("{}【GROUP_ACK_MSG】ACK事件处理完成 - msgId:{}, 已读确认",
                TAG, ackMsgAO.getMsgId());

        } catch (Exception e) {
            log.error("{}【GROUP_ACK_MSG】处理群ACK事件异常 - msgId:{}", TAG, ackMsgAO.getMsgId(), e);
        }
    }

    /**
     * 处理 GROUP_WITHDRAW_MSG(130) - 群消息撤回事件
     * 查询本地在线成员，推送撤回通知（GroupWithdrawPush）给所有在线群成员
     */
    private void handleGroupWithdrawMsg(String data) {
        long startTime = System.currentTimeMillis();
        GroupWithdrawMsgAO withdrawMsgAO = JSONUtil.toBean(data, GroupWithdrawMsgAO.class);
        log.info("{}【GROUP_WITHDRAW_MSG-解析成功】msgId:{}, groupId:{}, fromUserId:{}, isAdmin:{}",
            TAG, withdrawMsgAO.getMsgId(), withdrawMsgAO.getGroupId(),
            withdrawMsgAO.getFromUserId(), withdrawMsgAO.getIsAdmin());

        // 查询本地在线成员（Hash分片方案，同GROUP_SEND_MSG逻辑）
        Set<String> localOnlineMembers = groupServerMemberService.getLocalGroupMembers(withdrawMsgAO.getGroupId());

        if (localOnlineMembers == null || localOnlineMembers.isEmpty()) {
            log.debug("{}【GROUP_WITHDRAW_MSG-本地无成员】本地无在线成员 - groupId:{}", TAG, withdrawMsgAO.getGroupId());
            return;
        }

        log.info("{}【GROUP_WITHDRAW_MSG-本地成员】本地在线成员数 - groupId:{}, count:{}",
            TAG, withdrawMsgAO.getGroupId(), localOnlineMembers.size());

        // 构建 GroupWithdrawPush proto
        GroupWithdrawPush withdrawPush = GroupWithdrawPush.newBuilder()
            .setMsgId(ProtoConverterUtil.snowflakeStringToLong(withdrawMsgAO.getMsgId()))
            .setFrom(ProtoConverterUtil.snowflakeStringToLong(withdrawMsgAO.getFromUserId()))
            .setGroupId(ProtoConverterUtil.snowflakeStringToLong(withdrawMsgAO.getGroupId()))
            .setOperatorNickname("") // 客户端根据from本地查询昵称
            .setWithdrawTime(withdrawMsgAO.getWithdrawTime() != null ? withdrawMsgAO.getWithdrawTime() : System.currentTimeMillis())
            .setIsAdmin(withdrawMsgAO.getIsAdmin() != null && withdrawMsgAO.getIsAdmin())
            .build();

        // 构建 ImProtoResponse wrapper
        ImProtoResponse response = ImProtoResponse.newBuilder()
            .setType(MsgType.GROUP_WITHDRAW)
            .setPayload(com.google.protobuf.ByteString.copyFrom(withdrawPush.toByteArray()))
            .setCode(ProtoResponseCode.SUCCESS)
            .build();

        byte[] responseBytes = response.toByteArray();

        // 推送给所有本地在线群成员（包括撤回操作人本人，以便客户端同步UI状态）
        int successCount = 0;
        int failCount = 0;

        for (String userId : localOnlineMembers) {
            Channel channel = localChannelManager.getChannelByUserId(userId);
            if (channel != null && channel.isActive()) {
                try {
                    ByteBuf buf = Unpooled.wrappedBuffer(responseBytes);
                    channel.writeAndFlush(new BinaryWebSocketFrame(buf))
                        .addListener(future -> {
                            if (future.isSuccess()) {
                                log.debug("{}【GROUP_WITHDRAW_MSG-推送成功】userId:{}, msgId:{}, groupId:{}",
                                    TAG, userId, withdrawMsgAO.getMsgId(), withdrawMsgAO.getGroupId());
                            } else {
                                log.warn("{}【GROUP_WITHDRAW_MSG-推送失败】userId:{}, msgId:{}, groupId:{}",
                                    TAG, userId, withdrawMsgAO.getMsgId(), withdrawMsgAO.getGroupId());
                            }
                        });
                    successCount++;
                } catch (Exception e) {
                    log.error("{}【GROUP_WITHDRAW_MSG-推送异常】userId:{}, msgId:{}", TAG, userId, withdrawMsgAO.getMsgId(), e);
                    failCount++;
                }
            } else {
                log.warn("{}【GROUP_WITHDRAW_MSG-Channel无效】用户Channel不存在或不活跃 - userId:{}", TAG, userId);
                failCount++;
            }
        }

        long totalCost = System.currentTimeMillis() - startTime;
        log.info("{}【GROUP_WITHDRAW_MSG-推送完成】groupId:{}, msgId:{}, localMembers:{}, success:{}, fail:{}, totalCost:{}ms",
            TAG, withdrawMsgAO.getGroupId(), withdrawMsgAO.getMsgId(),
            localOnlineMembers.size(), successCount, failCount, totalCost);
    }

    /**
     * 处理 GROUP_MENTION_MSG(140) - 群@成员通知事件
     * 解析被@的用户ID列表，仅向被@且在本机在线的用户推送特殊mention通知
     */
    private void handleGroupMentionMsg(String data) {
        long startTime = System.currentTimeMillis();
        GroupSendMsgAO mentionAO = JSONUtil.toBean(data, GroupSendMsgAO.class);
        log.info("{}【GROUP_MENTION_MSG-解析成功】msgId:{}, groupId:{}, fromUserId:{}",
            TAG, mentionAO.getMsgId(), mentionAO.getGroupId(), mentionAO.getFromUserId());

        // 从消息内容中提取被@的用户ID列表
        String content = mentionAO.getMsgContent();
        if (content == null || !content.startsWith("mentionedUserIds:")) {
            log.warn("{}【GROUP_MENTION_MSG-格式错误】msgContent格式不正确 - content:{}", TAG, content);
            return;
        }

        String[] mentionedIds = content.substring("mentionedUserIds:".length()).split(",");
        if (mentionedIds.length == 0) {
            log.debug("{}【GROUP_MENTION_MSG-无被@成员】msgId:{}", TAG, mentionAO.getMsgId());
            return;
        }

        // 构建mention推送proto（复用GroupMsgPush，客户端根据MsgType.GROUP_MENTION区分）
        GroupMsgPush mentionPush = GroupMsgPush.newBuilder()
            .setMsgId(ProtoConverterUtil.snowflakeStringToLong(mentionAO.getMsgId()))
            .setFrom(ProtoConverterUtil.snowflakeStringToLong(mentionAO.getFromUserId()))
            .setGroupId(ProtoConverterUtil.snowflakeStringToLong(mentionAO.getGroupId()))
            .setContent(mentionAO.getMsgContent())
            .setTime(System.currentTimeMillis())
            .build();

        ImProtoResponse response = ImProtoResponse.newBuilder()
            .setType(MsgType.GROUP_MENTION)
            .setPayload(com.google.protobuf.ByteString.copyFrom(mentionPush.toByteArray()))
            .setCode(ProtoResponseCode.SUCCESS)
            .build();

        byte[] responseBytes = response.toByteArray();

        // 仅向被@且在本机在线的用户推送
        int successCount = 0;
        for (String mentionedUserId : mentionedIds) {
            if (mentionedUserId.isEmpty()) continue;

            Channel channel = localChannelManager.getChannelByUserId(mentionedUserId);
            if (channel != null && channel.isActive()) {
                try {
                    ByteBuf buf = Unpooled.wrappedBuffer(responseBytes);
                    channel.writeAndFlush(new BinaryWebSocketFrame(buf))
                        .addListener(future -> {
                            if (future.isSuccess()) {
                                log.debug("{}【GROUP_MENTION_MSG-推送成功】userId:{}, msgId:{}",
                                    TAG, mentionedUserId, mentionAO.getMsgId());
                            } else {
                                log.warn("{}【GROUP_MENTION_MSG-推送失败】userId:{}, msgId:{}",
                                    TAG, mentionedUserId, mentionAO.getMsgId());
                            }
                        });
                    successCount++;
                } catch (Exception e) {
                    log.error("{}【GROUP_MENTION_MSG-推送异常】userId:{}, msgId:{}",
                        TAG, mentionedUserId, mentionAO.getMsgId(), e);
                }
            }
        }

        long totalCost = System.currentTimeMillis() - startTime;
        log.info("{}【GROUP_MENTION_MSG-推送完成】groupId:{}, msgId:{}, mentionedCount:{}, success:{}, totalCost:{}ms",
            TAG, mentionAO.getGroupId(), mentionAO.getMsgId(), mentionedIds.length, successCount, totalCost);
    }

    /**
     * 处理 GROUP_READ_RECEIPT_PUSH(152) - 群已读回执实时推送（A1）。
     * 广播模式下每台 im-connect 只推本机在线的被覆盖作者，离线作者由重进会话兜底。
     */
    private void handleGroupReadReceiptPush(String data) {
        GroupReadReceiptPushAO ao = JSONUtil.toBean(data, GroupReadReceiptPushAO.class);
        if (ao == null || ao.getSenderUserIds() == null || ao.getSenderUserIds().isEmpty()) {
            return;
        }
        log.info("{}【GROUP_READ_RECEIPT_PUSH-解析成功】groupId:{}, reader:{}, senders:{}",
            TAG, ao.getGroupId(), ao.getReaderUserId(), ao.getSenderUserIds().size());

        ImProtoResponse response = ImProtoResponse.newBuilder()
            .setType(MsgType.READ_RECEIPT_PUSH)
            .setPayload(com.google.protobuf.ByteString.copyFrom(
                buildReadReceiptPush(ao).toByteArray()))
            .setCode(ProtoResponseCode.SUCCESS)
            .build();
        byte[] responseBytes = response.toByteArray();

        int successCount = 0;
        for (String senderUserId : ao.getSenderUserIds()) {
            if (senderUserId == null || senderUserId.isEmpty()) {
                continue;
            }
            Channel channel = localChannelManager.getChannelByUserId(senderUserId);
            if (channel == null || !channel.isActive()) {
                continue;
            }
            try {
                ByteBuf buf = Unpooled.wrappedBuffer(responseBytes);
                channel.writeAndFlush(new BinaryWebSocketFrame(buf))
                    .addListener(future -> {
                        if (future.isSuccess()) {
                            log.debug("{}【GROUP_READ_RECEIPT_PUSH-推送成功】userId:{}, groupId:{}",
                                TAG, senderUserId, ao.getGroupId());
                        } else {
                            log.warn("{}【GROUP_READ_RECEIPT_PUSH-推送失败】userId:{}, groupId:{}",
                                TAG, senderUserId, ao.getGroupId());
                        }
                    });
                successCount++;
            } catch (Exception e) {
                log.error("{}【GROUP_READ_RECEIPT_PUSH-推送异常】userId:{}", TAG, senderUserId, e);
            }
        }
        log.info("{}【GROUP_READ_RECEIPT_PUSH-推送完成】groupId:{}, reader:{}, senders:{}, success:{}",
            TAG, ao.getGroupId(), ao.getReaderUserId(), ao.getSenderUserIds().size(), successCount);
    }

    /**
     * 处理群通话信令 170-173（feat-call-group-signal）。
     *
     * data 结构（与 im-business VideoCallServiceImpl.sendGroupCallSignal 对齐）：
     *   groupId/callId/roomName/callerId/mediaType/targetUserIds
     *   170 另带 inviteeUserIds/groupName/inviteeCount
     *   171 另带 joinUserId；172 另带 leaveUserId；173 另带 duration
     *
     * 推送策略：targetUserIds(或 inviteeUserIds) ∩ getLocalGroupMembers(groupId)，
     * 逐个构造对应 proto 下推；不推全群，避免给无关在线成员发通话信令。
     *
     * proto 下推：
     *   170/171/172 → CallPush（groupId/scene=2/roomName/groupName/inviteeCount，to=当前目标）
     *   173 → CallEndReq（groupId/scene=2/duration，to=当前目标），让所有目标成员退房
     */
    private void handleGroupCallSignal(String data, int eventType) {
        long startTime = System.currentTimeMillis();
        Map<String, Object> dataMap = JSONUtil.toBean(data, Map.class);
        if (dataMap == null) {
            log.warn("{}【群通话信令】data 反序列化为空，跳过 - eventType:{}", TAG, eventType);
            return;
        }
        String groupId = asString(dataMap.get("groupId"));
        if (groupId == null || groupId.isEmpty()) {
            log.warn("{}【群通话信令】groupId 为空，跳过 - eventType:{}", TAG, eventType);
            return;
        }
        String callId = asString(dataMap.get("callId"));

        // 170 INVITE：target 取 inviteeUserIds；171/172/173：target 取 targetUserIds
        List<String> rawTargets;
        if (eventType == ImConstant.ClusterEventTypeConstant.GROUP_CALL_INVITE) {
            rawTargets = asStringList(dataMap.get("inviteeUserIds"));
        } else {
            rawTargets = asStringList(dataMap.get("targetUserIds"));
        }
        if (rawTargets == null || rawTargets.isEmpty()) {
            log.debug("{}【群通话信令】无目标用户，跳过 - eventType:{}, callId:{}", TAG, eventType, callId);
            return;
        }

        // 查本机在线群成员，与目标求交集
        Set<String> localOnline = groupServerMemberService.getLocalGroupMembers(groupId);
        if (localOnline == null || localOnline.isEmpty()) {
            localOnline = groupServerMemberService.rebuildLocalGroupMembers(groupId);
        }
        Set<String> targets = filterLocalTargets(rawTargets, localOnline);
        if (targets.isEmpty()) {
            log.debug("{}【群通话信令】目标与本机在线无交集，跳过 - eventType:{}, callId:{}, groupId:{}",
                TAG, eventType, callId, groupId);
            return;
        }

        log.info("{}【群通话信令-解析成功】eventType:{}, callId:{}, groupId:{}, rawTargets:{}, localIntersect:{}",
            TAG, eventType, callId, groupId, rawTargets.size(), targets.size());

        int successCount = 0;
        int failCount = 0;
        for (String targetUserId : targets) {
            Channel channel = localChannelManager.getChannelByUserId(targetUserId);
            if (channel == null || !channel.isActive()) {
                failCount++;
                continue;
            }
            byte[] responseBytes;
            MsgType msgType;
            if (eventType == ImConstant.ClusterEventTypeConstant.GROUP_CALL_END) {
                CallEndReq endPush = buildGroupCallEndPush(dataMap, targetUserId);
                msgType = MsgType.CALL_END;
                responseBytes = wrapProto(msgType, endPush.toByteArray());
            } else {
                CallPush callPush = buildGroupCallPush(dataMap, targetUserId, eventType);
                msgType = MsgType.CALL_PUSH;
                responseBytes = wrapProto(msgType, callPush.toByteArray());
            }
            try {
                ByteBuf buf = Unpooled.wrappedBuffer(responseBytes);
                channel.writeAndFlush(new BinaryWebSocketFrame(buf))
                    .addListener(future -> {
                        if (future.isSuccess()) {
                            log.debug("{}【群通话信令-推送成功】eventType:{}, userId:{}, callId:{}",
                                TAG, eventType, targetUserId, callId);
                        } else {
                            log.warn("{}【群通话信令-推送失败】eventType:{}, userId:{}, callId:{}",
                                TAG, eventType, targetUserId, callId);
                        }
                    });
                successCount++;
            } catch (Exception e) {
                log.error("{}【群通话信令-推送异常】eventType:{}, userId:{}, callId:{}",
                    TAG, eventType, targetUserId, callId, e);
                failCount++;
            }
        }

        long totalCost = System.currentTimeMillis() - startTime;
        log.info("{}【群通话信令-推送完成】eventType:{}, callId:{}, groupId:{}, targets:{}, success:{}, fail:{}, totalCost:{}ms",
            TAG, eventType, callId, groupId, targets.size(), successCount, failCount, totalCost);
    }

    /**
     * targetUserIds(或 inviteeUserIds) ∩ 本机在线群成员。包可见以便单测。
     * 不推全群：只推交集。
     */
    Set<String> filterLocalTargets(List<String> rawTargets, Set<String> localOnline) {
        if (rawTargets == null || rawTargets.isEmpty() || localOnline == null || localOnline.isEmpty()) {
            return new LinkedHashSet<>();
        }
        Set<String> local = new LinkedHashSet<>(localOnline);
        Set<String> result = new LinkedHashSet<>();
        for (String uid : rawTargets) {
            if (uid != null && !uid.isEmpty() && local.contains(uid)) {
                result.add(uid);
            }
        }
        return result;
    }

    /**
     * 构造群通话 170 下推 CallPush。包可见以便单测。
     * 群通话广播时 to=当前推送目标 userId（proto field 3，逐个填充）。
     *
     * eventType 语义：
     *   170 INVITE  → to=目标被邀请人；带 groupName/inviteeCount
     * （171/172 首版不广播：成员进出由 LiveKit Participant 事件驱动，见 processMessage 注释）
     */
    CallPush buildGroupCallPush(Map<String, Object> data, String targetUserId, int eventType) {
        long callerIdLong = ProtoConverterUtil.snowflakeStringToLong(asString(data.get("callerId")));
        long targetLong = ProtoConverterUtil.snowflakeStringToLong(targetUserId);
        String groupId = asString(data.get("groupId"));

        CallPush.Builder builder = CallPush.newBuilder()
            .setSessionId(ProtoConverterUtil.snowflakeStringToLong(asString(data.get("callId"))))
            .setFrom(callerIdLong)
            .setTo(targetLong)
            .setCallType(asInt(data.get("mediaType"), 0))
            .setRoomName(asString(data.get("roomName")) == null ? "" : asString(data.get("roomName")))
            .setTime(System.currentTimeMillis())
            .setScene(2); // 群通话
        if (groupId != null && !groupId.isEmpty()) {
            builder.setGroupId(groupId);
        }
        String groupName = asString(data.get("groupName"));
        if (groupName != null) {
            builder.setGroupName(groupName);
        }
        // 发起人昵称/头像（im-review P1-2：来电页展示"XX 邀请你加入群通话"，缺了会恒降级"用户"）
        String callerName = asString(data.get("callerName"));
        if (callerName != null) {
            builder.setFromUserName(callerName);
        }
        String callerAvatar = asString(data.get("callerAvatar"));
        if (callerAvatar != null) {
            builder.setFromUserAvatar(callerAvatar);
        }
        Integer inviteeCount = asIntOrNull(data.get("inviteeCount"));
        if (inviteeCount != null) {
            builder.setInviteeCount(inviteeCountSafe(inviteeCount));
        }
        return builder.build();
    }

    /**
     * 构造群通话 173 下推 CallEndReq。包可见以便单测。
     * 让所有目标成员退房。
     */
    CallEndReq buildGroupCallEndPush(Map<String, Object> data, String targetUserId) {
        String groupId = asString(data.get("groupId"));
        CallEndReq.Builder builder = CallEndReq.newBuilder()
            .setSessionId(ProtoConverterUtil.snowflakeStringToLong(asString(data.get("callId"))))
            .setFrom(ProtoConverterUtil.snowflakeStringToLong(asString(data.get("callerId"))))
            .setTo(ProtoConverterUtil.snowflakeStringToLong(targetUserId))
            .setDuration(asInt(data.get("duration"), 0))
            .setTime(System.currentTimeMillis())
            .setScene(2); // 群通话
        if (groupId != null && !groupId.isEmpty()) {
            builder.setGroupId(groupId);
        }
        return builder.build();
    }

    private byte[] wrapProto(MsgType msgType, byte[] payloadBytes) {
        ImProtoResponse response = ImProtoResponse.newBuilder()
            .setType(msgType)
            .setPayload(com.google.protobuf.ByteString.copyFrom(payloadBytes))
            .setCode(ProtoResponseCode.SUCCESS)
            .build();
        return response.toByteArray();
    }

    private static String asString(Object val) {
        return val == null ? null : val.toString();
    }

    private static List<String> asStringList(Object val) {
        if (val == null) {
            return null;
        }
        if (val instanceof List) {
            List<?> list = (List<?>) val;
            List<String> result = new ArrayList<>(list.size());
            for (Object o : list) {
                if (o != null) {
                    result.add(o.toString());
                }
            }
            return result;
        }
        return null;
    }

    private static int asInt(Object val, int def) {
        if (val == null) {
            return def;
        }
        if (val instanceof Number) {
            return ((Number) val).intValue();
        }
        try {
            return Integer.parseInt(val.toString());
        } catch (NumberFormatException e) {
            return def;
        }
    }

    private static Integer asIntOrNull(Object val) {
        if (val == null) {
            return null;
        }
        if (val instanceof Number) {
            return ((Number) val).intValue();
        }
        try {
            return Integer.parseInt(val.toString());
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static int inviteeCountSafe(Integer val) {
        return val == null ? 0 : val;
    }

    /**
     * 构建群已读回执下行 proto（A1）。包可见以便单测。
     * 客户端忽略 proto chatId 并从 toUserId 重建会话ID，这里置 0。
     */
    ReadReceiptPush buildReadReceiptPush(GroupReadReceiptPushAO ao) {
        return ReadReceiptPush.newBuilder()
            .setChatId(0L)
            .setFromUserId(ProtoConverterUtil.snowflakeStringToLong(ao.getReaderUserId()))
            .setToUserId(ProtoConverterUtil.snowflakeStringToLong(ao.getGroupId()))
            .setLastReadMsgId(ProtoConverterUtil.snowflakeStringToLong(ao.getLastReadMsgId()))
            .setChatType(2)
            .build();
    }


    /**
     * 构建群消息下行 proto（fix-group-profile-at 批次C）。
     * 包可见以便单测；在原有字段基础上补 atUserIds(field 16) + atAll(field 17)，
     * 使接收端 SDK 能据 field 16 触发被@提醒。
     */
    GroupMsgPush buildGroupMsgPush(GroupSendMsgAO packet) {
        GroupMsgPush.Builder builder = GroupMsgPush.newBuilder()
            .setMsgId(ProtoConverterUtil.snowflakeStringToLong(packet.getMsgId()))
            .setFrom(ProtoConverterUtil.snowflakeStringToLong(packet.getFromUserId()))
            .setFromNickname(packet.getFromNickname() != null ? packet.getFromNickname() : "")
            .setFromAvatar(packet.getFromAvatar() != null ? packet.getFromAvatar() : "")
            .setGroupId(ProtoConverterUtil.snowflakeStringToLong(packet.getGroupId()))
            .setGroupName(packet.getGroupName() != null ? packet.getGroupName() : "")
            .setFormat(packet.getMsgFormat())
            .setContent(packet.getMsgContent() != null ? packet.getMsgContent() : "")
            .setTime(packet.getMsgCreateTime())
            .setMemberCount(packet.getMemberCount() != null ? packet.getMemberCount() : 0);
        if (packet.getAtUserIds() != null && !packet.getAtUserIds().isEmpty()) {
            java.util.List<Long> atIds = new java.util.ArrayList<>();
            for (String id : packet.getAtUserIds()) {
                atIds.add(ProtoConverterUtil.snowflakeStringToLong(id));
            }
            builder.addAllAtUserIds(atIds);
        }
        builder.setAtAll(packet.getAtAll() != null && packet.getAtAll());
        // 引用回复（field 15）：AO 有值才下发，接收端 SDK hasReplyInfo() 判空
        if (packet.getReplyToMsgId() != null && !packet.getReplyToMsgId().isEmpty()) {
            ReplyInfo reply = ReplyInfo.newBuilder()
                    .setReplyToMsgId(ProtoConverterUtil.snowflakeStringToLong(packet.getReplyToMsgId()))
                    .setReplyToContent(packet.getReplyToContent() != null ? packet.getReplyToContent() : "")
                    .setReplyToUserId(ProtoConverterUtil.snowflakeStringToLong(
                            packet.getReplyToUserId() != null ? packet.getReplyToUserId() : "0"))
                    .setReplyToNickname(packet.getReplyToNickname() != null ? packet.getReplyToNickname() : "")
                    .build();
            builder.setReplyInfo(reply);
        }
        return builder.build();
    }

    /**
     * ch08 批 F（P0）：构建一次共享推送帧（unreleasable + duplicate 写多通道）。
     * 帧内容对所有接收者相同（GroupMsgPush 无 per-recipient 字段），
     * 单次 protobuf 构建序列化替代逐成员重复构建，消除 GC 分配放大。
     */
    private ByteBuf buildSharedPushFrame(GroupSendMsgAO packet) {
        GroupMsgPush pushMsg = buildGroupMsgPush(packet);
        ImProtoResponse response = ImProtoResponse.newBuilder()
            .setType(MsgType.GROUP_MSG_PUSH)
            .setPayload(com.google.protobuf.ByteString.copyFrom(pushMsg.toByteArray()))
            .setCode(ProtoResponseCode.SUCCESS)
            .build();
        return io.netty.buffer.Unpooled.unreleasableBuffer(
            io.netty.buffer.Unpooled.wrappedBuffer(response.toByteArray()));
    }

    /** 共享帧写通道：duplicate() 提供独立 readerIndex/writerIndex 视图。 */
    private boolean pushToChannel(Channel channel, ByteBuf sharedFrame) {
        try {
            io.netty.util.AttributeKey<String> userIdKey = io.netty.util.AttributeKey.valueOf(ImConstant.USER_ID);
            String userId = channel.attr(userIdKey).get();
            channel.writeAndFlush(new BinaryWebSocketFrame(sharedFrame.duplicate()))
                .addListener(future -> {
                    if (!future.isSuccess()) {
                        log.warn("{}【共享帧推送失败】userId:{}, error:{}", TAG, userId, future.cause() == null ? "" : future.cause().getMessage());
                    }
                });
            return true;
        } catch (Exception e) {
            log.error("{}【共享帧推送异常】userId:{}", TAG, userIdOrNull(channel), e);
            return false;
        }
    }

    private static String userIdOrNull(Channel channel) {
        try {
            io.netty.util.AttributeKey<String> userIdKey = io.netty.util.AttributeKey.valueOf(ImConstant.USER_ID);
            String v = channel.attr(userIdKey).get();
            return v == null ? "unknown" : v;
        } catch (Exception e) {
            return "unknown";
        }
    }

    private boolean pushToChannel(Channel channel, GroupSendMsgAO packet) {
        try {
            io.netty.util.AttributeKey<String> userIdKey = io.netty.util.AttributeKey.valueOf(ImConstant.USER_ID);
            String userId = channel.attr(userIdKey).get();

            // 构建 GroupMsgPush（含 @ 的 atUserIds/atAll，见 buildGroupMsgPush）
            GroupMsgPush pushMsg = buildGroupMsgPush(packet);

            // 构建 ImProtoResponse
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.GROUP_MSG_PUSH)
                .setPayload(com.google.protobuf.ByteString.copyFrom(pushMsg.toByteArray()))
                .setCode(ProtoResponseCode.SUCCESS)
                .build();

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);

            // 异步推送
            channel.writeAndFlush(new BinaryWebSocketFrame(buf))
                .addListener(future -> {
                    if (future.isSuccess()) {
                        log.debug("{}【推送成功】userId:{}, msgId:{}, groupId:{}",
                            TAG, userId, packet.getMsgId(), packet.getGroupId());
                    } else {
                        log.warn("{}【推送失败】userId:{}, msgId:{}, groupId:{}",
                            TAG, userId, packet.getMsgId(), packet.getGroupId());
                    }
                });

            return true;

        } catch (Exception e) {
            log.error("{}【推送异常】msgId:{}", TAG, packet.getMsgId(), e);
            return false;
        }
    }
}
