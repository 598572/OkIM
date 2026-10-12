package com.xzll.business.cluster.consumer;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.config.nacos.RocketMqConfig;
import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImGroupMsgRecordService;
import com.xzll.business.service.MobPushService;
import com.xzll.business.service.NotificationSettingsService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.MsgFormatEnum;
import com.xzll.common.pojo.request.GroupAckMsgAO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.pojo.request.GroupWithdrawMsgAO;
import com.xzll.common.pojo.request.ReadReceiptAO;
import com.xzll.business.handler.GroupMsgReadStatusHandler;
import com.xzll.common.rocketmq.RocketMQOrderConsumerListener;
import com.xzll.common.utils.RedissonUtils;
import lombok.extern.slf4j.Slf4j;
import org.apache.rocketmq.client.consumer.DefaultMQPushConsumer;
import org.apache.rocketmq.client.exception.MQClientException;
import org.apache.rocketmq.common.consumer.ConsumeFromWhere;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.stream.Collectors;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 群聊消息消费方 - 使用独立的Consumer实例
 * 处理群消息保存、离线消息、ACK确认、消息撤回等事件
 * 所有群消息持久化操作委托给 ImGroupMsgRecordService
 */
@Slf4j
@Component
public class GroupMsgEventConsumer implements InitializingBean {

    private static final String TAG = "[群消息消费者]";
    private static final String GROUP_TOPIC = ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC;
    private static final String CONSUMER_GROUP = "GROUP_MSG_EVENT_CONSUMER_GROUP";

    @Resource
    private RocketMqConfig rocketMqConfig;

    @Resource
    private ImGroupMsgRecordService imGroupMsgRecordService;

    @Resource
    private ImGroupMapper imGroupMapper;

    @Resource
    private ImGroupMemberMapper imGroupMemberMapper;

    @Resource
    private ChatListService chatListService;

    @Resource
    private MobPushService mobPushService;

    @Resource
    private NotificationSettingsService notificationSettingsService;

    @Resource
    private RedissonUtils redissonUtils;

    @Resource
    private GroupMsgReadStatusHandler groupMsgReadStatusHandler;

    @Resource
    private com.xzll.business.service.AssistantIndexEventPublisher assistantIndexEventPublisher;

    @Resource
    private com.xzll.business.service.AssistantGroupService assistantGroupService;

    /** 异步推送线程池，避免MobPush HTTP调用阻塞MQ消费线程 */
    private static final ExecutorService PUSH_EXECUTOR = Executors.newFixedThreadPool(4,
        r -> { Thread t = new Thread(r, "mob-push-async"); t.setDaemon(true); return t; });

    // ch08批D(P04)：群/成员 MySQL 查询 60s 本地缓存——每条群消息 3 次 MySQL（群+成员+成员列表），
    // 高吞吐群聊下放大明显。TTL 60s：退群/解散的生效延迟上限 60s（消费端二次校验兜底防脏写）。
    private static final long MEMBER_CACHE_TTL_MS = 60_000L;
    private final java.util.concurrent.ConcurrentHashMap<String, java.util.Optional<com.xzll.business.entity.mysql.ImGroup>> groupCache =
        new java.util.concurrent.ConcurrentHashMap<>();
    private final java.util.concurrent.ConcurrentHashMap<String, Long> groupCacheTs =
        new java.util.concurrent.ConcurrentHashMap<>();
    private final java.util.concurrent.ConcurrentHashMap<String, Boolean> memberCache =
        new java.util.concurrent.ConcurrentHashMap<>();
    private final java.util.concurrent.ConcurrentHashMap<String, Long> memberCacheTs =
        new java.util.concurrent.ConcurrentHashMap<>();

    private DefaultMQPushConsumer consumer;

    @Override
    public void afterPropertiesSet() throws Exception {
        consumer = new DefaultMQPushConsumer(CONSUMER_GROUP);
        consumer.setNamesrvAddr(rocketMqConfig.getServerAddr());

        RocketMqConfig.ConsumerConfig consumerConfig = rocketMqConfig.getConsumer();
        if (consumerConfig != null) {
            consumer.setConsumeThreadMin(consumerConfig.getConsumeThreadMin());
            consumer.setConsumeThreadMax(consumerConfig.getConsumeThreadMax());
            consumer.setMaxReconsumeTimes(consumerConfig.getMaxReconsumeTimes());
            consumer.setConsumeMessageBatchMaxSize(consumerConfig.getConsumeMessageBatchMaxSize());
            consumer.setConsumeTimeout(consumerConfig.getConsumeTimeout());
        }
        consumer.setConsumeFromWhere(ConsumeFromWhere.CONSUME_FROM_LAST_OFFSET);

        try {
            consumer.subscribe(GROUP_TOPIC, "*");
            log.info("{}订阅Topic成功: {}", TAG, GROUP_TOPIC);

            consumer.registerMessageListener(new RocketMQOrderConsumerListener(this::handleEvent));

            consumer.start();
            log.info("{}初始化完成，开始监听主题: {}, Consumer Group: {}, 消费模式: 顺序消费",
                TAG, GROUP_TOPIC, CONSUMER_GROUP);

        } catch (MQClientException e) {
            log.error("{}初始化失败", TAG, e);
            throw e;
        }
    }

    public void handleEvent(String topicName, com.xzll.common.rocketmq.ClusterEvent clusterEvent) {
        Integer clusterEventType = clusterEvent.getClusterEventType();
        if (Objects.isNull(clusterEventType)) {
            log.error("{}缺少必填参数clusterEventType，不处理，请检查消息发送方", TAG);
            return;
        }
        switch (clusterEventType) {
            case ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG:
                GroupSendMsgAO groupSendMsgAO = JSONUtil.toBean(clusterEvent.getData(), GroupSendMsgAO.class);
                if (validateGroupSendMsg(groupSendMsgAO)) {
                    metricMsgs.increment();
                    metricTick();
                    // ch08批B1(R01)：保存失败必须抛异常转 SUSPEND 重试，禁止忽略返回值静默丢消息
                    com.xzll.business.service.C2CSaveResult saveResult = imGroupMsgRecordService.saveGroupMsg(groupSendMsgAO);
                    if (saveResult.isFirstInsert()) {
                        metricPersisted.increment();
                    }
                    if (saveResult == com.xzll.business.service.C2CSaveResult.FAILED) {
                        throw new com.xzll.business.exception.MsgPersistFailedException(
                            "群消息保存失败 - groupId: " + groupSendMsgAO.getGroupId() + ", msgId: " + groupSendMsgAO.getMsgId());
                    }
                    // SEC-32: 群撤回广播前置校验的发送者索引（connect 层普通成员撤回反查）。
                    // TTL 5min 覆盖 2min 撤回窗，超窗索引自然过期=时间窗外撤回在广播层同样被拒。
                    // 写失败仅告警不阻断落库（fail-open 于此侧，connect 侧查不到索引 fail-closed）。
                    if (saveResult.isFirstInsert()) {
                        try {
                            redissonUtils.setStringWithStringCodec(
                                ImConstant.RedisKeyConstant.GROUP_MSG_SENDER_PREFIX + groupSendMsgAO.getMsgId(),
                                groupSendMsgAO.getFromUserId(), 5, java.util.concurrent.TimeUnit.MINUTES);
                        } catch (Exception e) {
                            log.warn("{}群撤回发送者索引写入失败（不阻断落库） - msgId: {}",
                                TAG, groupSendMsgAO.getMsgId(), e);
                        }
                        // 第12章 CH12-B：落库后索引通知（发布器内部兜底，不阻断主链路）
                        try {
                            assistantIndexEventPublisher.publishNotify(groupSendMsgAO.getChatId(), "GROUP",
                                groupSendMsgAO.getMsgId(), groupSendMsgAO.getMsgCreateTime());
                        } catch (Exception e) {
                            log.warn("{}助手索引通知发布异常（不阻断落库） - msgId: {}",
                                TAG, groupSendMsgAO.getMsgId(), e);
                        }
                        // 第12章 CH12-D：结构化提及命中机器人 → 触发群助手任务（内部吞异常）
                        try {
                            assistantGroupService.handleGroupMention(
                                groupSendMsgAO.getChatId(), groupSendMsgAO.getGroupId(),
                                groupSendMsgAO.getFromUserId(), groupSendMsgAO.getMsgContent(),
                                groupSendMsgAO.getMsgId(), groupSendMsgAO.getAtUserIds());
                        } catch (Exception e) {
                            log.warn("{}群助手提及触发异常（不阻断落库） - msgId: {}",
                                TAG, groupSendMsgAO.getMsgId(), e);
                        }
                        handleOfflineMembers(groupSendMsgAO);
                    }
                }
                return;
            case ImConstant.ClusterEventTypeConstant.GROUP_ACK_MSG:
                GroupAckMsgAO groupAckMsgAO = JSONUtil.toBean(clusterEvent.getData(), GroupAckMsgAO.class);
                // ch08批B1审查(P1-4)：ACK/撤回更新返回 false 含"业务性永久拒绝"（超时撤回、非本人、消息不存在），
                // 抛异常会让顺序队列头阻塞至死信——此处仅 ERROR 记录（丢失影响=状态更新缺账，非消息本体丢失）；
                // 瞬时故障导致的 false 同样降级记录，可由后续状态事件/客户端拉取收敛。
                if (!imGroupMsgRecordService.updateGroupMsgAckStatus(groupAckMsgAO)) {
                    log.error("{}群消息ACK状态更新失败 - groupId: {}, msgIds: {}",
                        TAG, groupAckMsgAO.getGroupId(), groupAckMsgAO.getMsgIds());
                }
                return;
            case ImConstant.ClusterEventTypeConstant.GROUP_WITHDRAW_MSG:
                GroupWithdrawMsgAO groupWithdrawMsgAO = JSONUtil.toBean(clusterEvent.getData(), GroupWithdrawMsgAO.class);
                if (!imGroupMsgRecordService.updateGroupMsgWithdrawStatus(groupWithdrawMsgAO)) {
                    log.error("{}群消息撤回状态更新失败 - groupId: {}, withdrawTime: {}",
                        TAG, groupWithdrawMsgAO.getGroupId(), groupWithdrawMsgAO.getWithdrawTime());
                } else {
                    // 第12章 CH12-B：撤回索引失效（墓碑；取数侧过滤兜底，双保险）
                    try {
                        assistantIndexEventPublisher.publishInvalidate(
                            groupWithdrawMsgAO.getChatId(), "GROUP",
                            groupWithdrawMsgAO.getMsgId(), null);
                    } catch (Exception e) {
                        log.warn("{}助手索引失效发布异常（不阻断撤回） - msgId: {}",
                            TAG, groupWithdrawMsgAO.getMsgId(), e);
                    }
                }
                return;
            case ImConstant.ClusterEventTypeConstant.GROUP_READ_RECEIPT:
                ReadReceiptAO groupReadReceiptAO = JSONUtil.toBean(clusterEvent.getData(), ReadReceiptAO.class);
                // 群聊：toUserId=groupId，fromUserId=阅读者，lastReadMsgId=已读水位线
                groupMsgReadStatusHandler.handleReadStatus(
                    groupReadReceiptAO.getToUserId(),
                    groupReadReceiptAO.getFromUserId(),
                    Long.parseLong(groupReadReceiptAO.getLastReadMsgId())
                );
                return;
            case ImConstant.ClusterEventTypeConstant.GROUP_READ_RECEIPT_PUSH:
                // im-business 不需要消费 152（推送给 im-connect），忽略避免告警刷屏
                return;
            default:
                log.warn("{}不适配的事件类型:{},请检查", TAG, clusterEvent);
        }
    }

    /**
     * 消费端二次校验：群组状态 + 发送者成员状态
     * 防止 connect 层缓存延迟导致已退出/已解散群的消息被存储
     */
    private boolean validateGroupSendMsg(GroupSendMsgAO msg) {
        // 校验群组是否存在且正常（ch08批D(P04)：60s 本地缓存）
        // ch08批B1审查(P2-7)：Optional 包装支持负缓存（死群不再每消息打 MySQL）
        boolean groupOk = groupCache.computeIfAbsent(msg.getGroupId(), k -> {
            ImGroup g = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                    .eq(ImGroup::getGroupId, msg.getGroupId())
                    .eq(ImGroup::getStatus, 1));
            groupCacheTs.put(msg.getGroupId(), System.currentTimeMillis());
            return java.util.Optional.ofNullable(g);
        }).isPresent();
        Long gTs = groupCacheTs.get(msg.getGroupId());
        if (gTs != null && System.currentTimeMillis() - gTs > MEMBER_CACHE_TTL_MS) {
            groupCache.remove(msg.getGroupId());
            groupOk = groupCache.computeIfAbsent(msg.getGroupId(), k -> {
                ImGroup g = imGroupMapper.selectOne(
                    new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, msg.getGroupId())
                        .eq(ImGroup::getStatus, 1));
                groupCacheTs.put(msg.getGroupId(), System.currentTimeMillis());
                return java.util.Optional.ofNullable(g);
            }).isPresent();
        }
        if (!groupOk) {
            log.warn("{}群组不存在或已解散，丢弃消息 - groupId:{}, msgId:{}", TAG, msg.getGroupId(), msg.getMsgId());
            return false;
        }
        // 校验发送者是否仍为群成员（ch08批D(P04)：60s 本地缓存）
        String memberKey = msg.getGroupId() + ":" + msg.getFromUserId();
        boolean memberOk = memberCache.computeIfAbsent(memberKey, k -> {
            ImGroupMember m = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                    .eq(ImGroupMember::getGroupId, msg.getGroupId())
                    .eq(ImGroupMember::getUserId, msg.getFromUserId())
                    .eq(ImGroupMember::getStatus, 1));
            memberCacheTs.put(memberKey, System.currentTimeMillis());
            return m != null;
        });
        Long mTs = memberCacheTs.get(memberKey);
        if (mTs != null && System.currentTimeMillis() - mTs > MEMBER_CACHE_TTL_MS) {
            memberCache.remove(memberKey);
            memberOk = memberCache.computeIfAbsent(memberKey, k -> {
                ImGroupMember m = imGroupMemberMapper.selectOne(
                    new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, msg.getGroupId())
                        .eq(ImGroupMember::getUserId, msg.getFromUserId())
                        .eq(ImGroupMember::getStatus, 1));
                memberCacheTs.put(memberKey, System.currentTimeMillis());
                return m != null;
            });
        }
        if (!memberOk) {
            log.warn("{}发送者不在群中，丢弃消息 - groupId:{}, userId:{}, msgId:{}",
                TAG, msg.getGroupId(), msg.getFromUserId(), msg.getMsgId());
            return false;
        }
        return true;
    }

    /**
     * 群离线推送（推拉结合）
     *
     * 推：更新离线成员的 Redis 会话列表元数据（最后一条消息摘要 + 未读计数）+ MobPush 通知
     * 拉：用户上线后/点击会话时，通过 API 拉取完整历史消息
     *
     * 性能优化：
     * - HMGET 批量查询指定成员在线状态（替代 HGETALL 全量扫描）
     * - MobPush 批量推送（收集所有离线别名一次发送，替代逐个推送）
     * - 异步线程池执行MobPush HTTP调用，不阻塞MQ消费线程
     */
    // ch08 批 F：群成员 60s 本地缓存（groupId -> 成员列表）
    private final java.util.Map<String, java.util.List<ImGroupMember>> groupMembersCache =
        new java.util.concurrent.ConcurrentHashMap<>();
    private final java.util.Map<String, Long> groupMembersCacheTs = new java.util.concurrent.ConcurrentHashMap<>();
    // ch08 批 F 群消费埋点：30s 窗口日志（消息数/落库数/成员查库次数/离线扇出次数）
    private final java.util.concurrent.atomic.LongAdder metricMsgs = new java.util.concurrent.atomic.LongAdder();
    private final java.util.concurrent.atomic.LongAdder metricPersisted = new java.util.concurrent.atomic.LongAdder();
    private final java.util.concurrent.atomic.LongAdder metricDbLookups = new java.util.concurrent.atomic.LongAdder();
    private final java.util.concurrent.atomic.LongAdder metricOfflineFanout = new java.util.concurrent.atomic.LongAdder();
    private volatile long metricWindowStart = System.currentTimeMillis();

    private void metricTick() {
        long now = System.currentTimeMillis();
        if (now - metricWindowStart >= 30_000L) {
            synchronized (this) {
                if (now - metricWindowStart >= 30_000L) {
                    long secs = Math.max(1, (now - metricWindowStart) / 1000);
                    log.info("{}[群消费埋点 30s窗口] 消息数={} ({}行/s) 落库={} 成员查库={} 离线扇出={}",
                        TAG, metricMsgs.sumThenReset(), metricMsgs.sum() / secs,
                        metricPersisted.sumThenReset(), metricDbLookups.sumThenReset(),
                        metricOfflineFanout.sumThenReset());
                    metricWindowStart = now;
                }
            }
        }
    }
    private static final long GROUP_MEMBERS_CACHE_MS = 60_000L;

    private List<ImGroupMember> loadGroupMembersCached(String groupId) {
        if (groupId == null) {
            return List.of();
        }
        long now = System.currentTimeMillis();
        Long ts = groupMembersCacheTs.get(groupId);
        if (ts != null && now - ts < GROUP_MEMBERS_CACHE_MS) {
            List<ImGroupMember> cached = groupMembersCache.get(groupId);
            if (cached != null) {
                return cached;
            }
        }
        List<ImGroupMember> members = imGroupMemberMapper.selectList(
            new LambdaQueryWrapper<ImGroupMember>()
                .eq(ImGroupMember::getGroupId, groupId)
                .eq(ImGroupMember::getStatus, 1));
        groupMembersCache.put(groupId, members);
        groupMembersCacheTs.put(groupId, now);
        return members;
    }

    private void handleOfflineMembers(GroupSendMsgAO msg) {
        try {
            // 1. 查询群内所有正常成员（ch08 批 F：60s 本地缓存——每条群消息一次全量查库
            //    在高吞吐下打爆 MySQL；群成员变更低频，60s 窗口的可见性延迟可接受，
            //    与 validateGroupSendMsg 的缓存语义一致）
            metricDbLookups.increment();
            List<ImGroupMember> members = loadGroupMembersCached(msg.getGroupId());
            metricOfflineFanout.increment();

            if (members.size() <= 1) {
                return;
            }

            // 2.【优化】HMGET 批量查询指定成员在线状态（替代 HGETALL 全量扫描）
            List<String> memberUserIds = members.stream()
                .map(ImGroupMember::getUserId)
                .filter(uid -> !uid.equals(msg.getFromUserId()))
                .collect(Collectors.toList());

            Map<String, String> onlineStatus;
            try {
                onlineStatus = redissonUtils.batchGetHash(
                    ImConstant.RedisKeyConstant.LOGIN_STATUS_PREFIX, memberUserIds);
            } catch (Exception e) {
                log.error("{}批量查询在线状态失败，使用空Map - groupId:{}", TAG, msg.getGroupId(), e);
                onlineStatus = Map.of();
            }
            String onlineValue = ImConstant.UserStatus.ON_LINE.getValue().toString();

            // 未读分级（feat-call-robustness-quality D7）：群通话终态 CALL_MSG(12) 带 noUnreadUserIds 快照
            // （发起人+已加入成员，发送侧事务内组装），名单内离线成员只更新元数据、不递增未读。
            // 普通群消息不带该字段，行为完全不变；消费侧禁止反查 video_call_member（时点不一致）。
            Set<String> noUnreadUserIds = (Integer.valueOf(MsgFormatEnum.CALL_MSG.getCode()).equals(msg.getMsgFormat())
                    && msg.getNoUnreadUserIds() != null)
                    ? new HashSet<>(msg.getNoUnreadUserIds()) : Collections.emptySet();

            // 3. 遍历成员：更新离线会话元数据 + 收集待推送别名
            List<String> offlineAliases = new ArrayList<>();
            int offlineCount = 0;

            // ch08批D(P04)：离线成员元数据更新批量收集，一次 RBatch 往返完成（原逐成员 1 次 RTT/人）
            long msgTs = msg.getMsgCreateTime() != null ? msg.getMsgCreateTime() : System.currentTimeMillis();
            java.util.List<com.xzll.business.service.ChatMetaUpdate> metaUpdates = new ArrayList<>();

            for (String userId : memberUserIds) {
                // 在线 → 跳过（在线成员由connect模块WebSocket推送）
                if (onlineValue.equals(onlineStatus.get(userId))) {
                    continue;
                }

                metaUpdates.add(new com.xzll.business.service.ChatMetaUpdate(
                    userId, msg.getChatId(), msg.getMsgId(), msg.getFromUserId(),
                    msgTs, !noUnreadUserIds.contains(userId)));

                offlineCount++;

                // 通知开关过滤（REQ-FIX-010）：关闭群推送或处于免打扰时段的
                // 离线成员不收集为推送别名（会话元数据已照常更新，不影响未读）。
                // 参照 C2C 活路径 C2COffLineMsgHandler 的 isPushAllowed 消费。
                try {
                    if (!notificationSettingsService.isPushAllowed(userId, "group")) {
                        continue;
                    }
                } catch (Exception e) {
                    log.warn("{}查询通知设置失败，跳过该成员推送 - userId:{}, groupId:{}",
                        TAG, userId, msg.getGroupId(), e);
                    continue;
                }

                offlineAliases.add(userId);
            }

            // 4.【ch08批D(P04)】批量落离线成员元数据（1 次网络往返）
            if (!metaUpdates.isEmpty()) {
                try {
                    chatListService.batchUpdateChatListMetadata(metaUpdates);
                } catch (Exception e) {
                    log.warn("{}批量更新离线成员会话元数据失败 - groupId:{}, 条数:{}",
                        TAG, msg.getGroupId(), metaUpdates.size(), e);
                }
            }

            // 5.【优化】MobPush 聚合推送 + 异步执行（同群5s内合并为一条通知）
            if (!offlineAliases.isEmpty() && mobPushService.isEnabled()) {
                final List<String> aliases = new ArrayList<>(offlineAliases);
                final String pushContent = buildPushContent(msg.getMsgFormat(), msg.getMsgContent());
                CompletableFuture.runAsync(() -> {
                    try {
                        Map<String, String> extras = new HashMap<>();
                        extras.put("type", "group_message");
                        extras.put("msgId", msg.getMsgId());
                        extras.put("groupId", msg.getGroupId());
                        extras.put("chatId", msg.getChatId());
                        // 聚合推送：同群5秒内多条消息合并为一条通知
                        mobPushService.pushToAliasesAggregated(
                            msg.getGroupId(), aliases, "群消息", pushContent, extras);
                    } catch (Exception e) {
                        log.warn("{}MobPush聚合推送失败(不影响主流程) - groupId:{}, msgId:{}, aliasCount:{}",
                            TAG, msg.getGroupId(), msg.getMsgId(), aliases.size(), e);
                    }
                }, PUSH_EXECUTOR);
            }

            if (offlineCount > 0) {
                log.info("{}群离线推送完成 - groupId:{}, msgId:{}, 离线成员数:{}/{}",
                    TAG, msg.getGroupId(), msg.getMsgId(), offlineCount, memberUserIds.size());
            }
        } catch (Exception e) {
            log.error("{}群离线推送异常(不影响消息存储) - groupId:{}, msgId:{}",
                TAG, msg.getGroupId(), msg.getMsgId(), e);
        }
    }

    /**
     * 构建推送内容预览
     */
    private String buildPushContent(Integer msgFormat, String content) {
        int format = msgFormat != null ? msgFormat : 1;
        switch (format) {
            case 1:
                if (content == null || content.isEmpty()) return "您有一条新群消息";
                return content.length() > 50 ? content.substring(0, 50) + "..." : content;
            case 2:  return "[语音消息]";
            case 3:  return "[位置消息]";
            case 4:  return "[图片]";
            case 5:  return "[视频]";
            case 6:  return "[文件]";
            case 7:  return "[表情]";
            case 8:
                if (content != null && !content.isEmpty()) {
                    try {
                        cn.hutool.json.JSONObject json = cn.hutool.json.JSONUtil.parseObj(content);
                        String title = json.getStr("title");
                        if (title != null && !title.isEmpty()) return "[链接] " + title;
                    } catch (Exception ignored) {}
                }
                return "[链接消息]";
            case 9:  return content != null && !content.isEmpty() ? content : "[系统消息]";
            case 10: return "[撤回了一条消息]";
            case 21: // AI 回答卡（M2）：推送预览取正文，不透出 JSON 原文
                if (content != null && !content.isEmpty()) {
                    try {
                        cn.hutool.json.JSONObject json = cn.hutool.json.JSONUtil.parseObj(content);
                        String text = json.getStr("text");
                        if (text == null || text.isEmpty()) {
                            text = json.getStr("fallback");
                        }
                        if (text != null && !text.isEmpty()) {
                            return "[AI助手] " + (text.length() > 50 ? text.substring(0, 50) + "..." : text);
                        }
                    } catch (Exception ignored) {}
                }
                return "[AI助手] 新回答";
            default:
                if (content == null || content.isEmpty()) return "您有一条新群消息";
                return content.length() > 50 ? content.substring(0, 50) + "..." : content;
        }
    }
}
