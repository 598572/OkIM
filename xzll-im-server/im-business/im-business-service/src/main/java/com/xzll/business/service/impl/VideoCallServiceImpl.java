package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mysql.VideoCallMember;
import com.xzll.business.entity.mysql.VideoCallSession;
import com.xzll.business.handler.c2c.C2CSendMsgHandler;
import com.xzll.business.mapper.VideoCallMemberMapper;
import com.xzll.business.mapper.VideoCallSessionMapper;
import com.xzll.business.service.VideoCallService;
import com.xzll.business.service.ChatListService;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.MsgFormatEnum;
import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.exception.XzllBusinessException;
import com.xzll.common.grpc.GrpcMessageService;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.util.msgId.SnowflakeIdService;
import com.xzll.grpc.C2CMsgPush;
import cn.hutool.json.JSONUtil;
import jakarta.annotation.Resource;
import java.time.LocalDateTime;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * 音视频通话服务实现
 */
@Slf4j
@Service
public class VideoCallServiceImpl implements VideoCallService {

    @Resource
    private VideoCallSessionMapper sessionMapper;

    @Resource
    private VideoCallMemberMapper memberMapper;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private C2CSendMsgHandler c2CSendMsgHandler;

    @Resource
    private GrpcMessageService grpcMessageService;

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Resource
    private ChatListService chatListService;

    @Resource
    private com.xzll.business.mapper.ImGroupMemberMapper imGroupMemberMapper;

    @Resource
    private com.xzll.business.service.ImGroupService imGroupService;

    @Resource
    private com.xzll.business.mapper.ImUserMapper imUserMapper;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public VideoCallSession initiateCall(String callerId, String calleeId, int mediaType) {
        String callId = snowflakeIdService.generateSimpleMessageId();
        String roomName = "room_" + callId;

        // 创建会话
        VideoCallSession session = new VideoCallSession();
        session.setCallId(callId);
        session.setCallerId(callerId);
        session.setCalleeId(calleeId);
        session.setRoomName(roomName);
        session.setMediaType(mediaType);
        session.setStatus(0); // 呼叫中
        session.setCreateTime(LocalDateTime.now()); // 显式写入，确保响应 createTime 非 null
        sessionMapper.insert(session);

        // 创建成员记录
        VideoCallMember callerMember = new VideoCallMember();
        callerMember.setCallId(callId);
        callerMember.setUserId(callerId);
        callerMember.setRole(1); // 呼叫人
        callerMember.setStatus(1); // 已加入
        callerMember.setJoinTime(LocalDateTime.now());
        memberMapper.insert(callerMember);

        VideoCallMember calleeMember = new VideoCallMember();
        calleeMember.setCallId(callId);
        calleeMember.setUserId(calleeId);
        calleeMember.setRole(2); // 被呼叫人
        calleeMember.setStatus(0); // 待接听
        memberMapper.insert(calleeMember);

        log.info("[VideoCall] 发起通话: callId={}, caller={}, callee={}, mediaType={}",
                callId, callerId, calleeId, mediaType);

        // feat-call-c2c-experience：发 60s 延迟消息，到点查 status 兜底离线未接来电（design D3）
        sendTimeoutDelayMessage(callId);

        return session;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void answerCall(String callId, String userId) {
        VideoCallSession session = getByCallId(callId);
        if (session == null) {
            throw new XzllBusinessException("通话不存在");
        }
        // feat-call-robustness-quality D1：终态守卫——迟到 answer 返回明确业务码，不产生副作用
        assertCallNotTerminal(session, "接听");

        // CAS 条件更新：仅 status=0(呼叫中)才置通话中，与 endCall/onTimeout/rejectCall 的 status=0 迁移互斥，
        // 闭合状态机（feat-call-c2c-experience-03 回归验证：answerCall 无 CAS 会让 endCall eq 钉死产生并发丢终态消息缺口）
        LocalDateTime now = LocalDateTime.now();
        int updated = sessionMapper.update(null,
                Wrappers.<VideoCallSession>update()
                        .eq("call_id", callId)
                        .eq("status", 0)
                        .set("status", 1) // 通话中
                        .set("start_time", now));
        if (updated == 0) {
            // 并发被 endCall/onTimeout/rejectCall 抢先置终态，幂等忽略
            log.info("[VideoCall] 接听通话：callId={} 已非呼叫中，CAS updated=0 忽略", callId);
            return;
        }
        session.setStatus(1);
        session.setStartTime(now);

        // 更新被呼叫人成员状态
        LambdaQueryWrapper<VideoCallMember> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(VideoCallMember::getCallId, callId)
               .eq(VideoCallMember::getUserId, userId);
        VideoCallMember member = memberMapper.selectOne(wrapper);
        if (member != null) {
            member.setStatus(1); // 已接听
            member.setJoinTime(LocalDateTime.now());
            memberMapper.updateById(member);
        }

        log.info("[VideoCall] 接听通话: callId={}, userId={}", callId, userId);
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void rejectCall(String callId, String userId, int reason) {
        // 锁读守卫（feat-call-robustness-quality D1 + im-review P1 同源）：防守卫与 member 更新间并发终态
        VideoCallSession session = getByCallIdForUpdate(callId);
        if (session == null) {
            throw new XzllBusinessException("通话不存在");
        }
        // feat-call-robustness-quality D1：终态守卫——迟到 reject 返回明确业务码，不改 member 不发消息
        assertCallNotTerminal(session, "拒绝");

        int targetStatus = reason == 3 ? 3 : 4; // 3=无人接听(超时) / 4=已拒绝(手动/忙线)
        // CAS 条件更新：仅 status=0(呼叫中)才置终态，防并发 reject/endCall 重复发消息
        int updated = sessionMapper.update(null,
                Wrappers.<VideoCallSession>update()
                        .eq("call_id", callId)
                        .eq("status", 0)
                        .set("status", targetStatus)
                        .set("end_time", LocalDateTime.now()));

        // 更新被呼叫人成员状态
        LambdaQueryWrapper<VideoCallMember> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(VideoCallMember::getCallId, callId)
               .eq(VideoCallMember::getUserId, userId);
        VideoCallMember member = memberMapper.selectOne(wrapper);
        if (member != null) {
            member.setStatus(2); // 已拒绝
            memberMapper.updateById(member);
        }

        // feat-call-c2c-experience：仅首个进入终态(updated>0)才发 CALL 消息两条，并发重复跳过
        if (updated > 0) {
            session.setStatus(targetStatus);
            sendCallEndMsg(session, targetStatus, 0, reason);
        }
        log.info("[VideoCall] 拒绝通话: callId={}, userId={}, reason={}, updated={}", callId, userId, reason, updated);
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void endCall(String callId, String userId, int duration) {
        VideoCallSession session = getByCallId(callId);
        if (session == null) {
            throw new XzllBusinessException("通话不存在");
        }

        // 按 status 分支判定（feat-call-c2c-experience-03：用 status 不用 start_time，
        // 防 rejectCall 置4后 start_time 仍 NULL 被误判为未接通；钉死读到状态防 answerCall 并发串台）
        int curStatus = session.getStatus();
        LocalDateTime now = LocalDateTime.now();
        int targetStatus;
        int setDuration;
        Integer reason;

        if (curStatus == 0) {
            // 呼叫中未接通 → 主叫主动取消：落 status=2 + 强制 duration=0（不信客户端传值）+ reason=1
            // 客户端 getCallSummary 命中 status=2&duration=0 → "已取消"，不再显示"通话 0:0N"
            targetStatus = 2;
            setDuration = 0;
            reason = 1;
        } else if (curStatus == 1) {
            // 通话中 → 正常结束：status=2 + 服务端按 session.start_time 计算 duration（feat-call-robustness-quality D4
            // 计时口径统一，与群通话同源；不信客户端传值）+ 无 reason
            targetStatus = 2;
            setDuration = session.getStartTime() == null ? 0
                    : (int) java.time.Duration.between(session.getStartTime(), now).getSeconds();
            reason = null;
        } else {
            // 已终态(2/3/4)：幂等，仅更新成员离开时间，不发消息（保留 rejectCall/onTimeout 终态守卫）
            log.info("[VideoCall] 结束通话：callId={} 已终态(status={})，仅更新成员离开时间", callId, curStatus);
            updateMemberLeaveTime(callId);
            return;
        }

        // CAS 钉死读到状态，杜绝并发下 status=0 与 status=1 串台误杀真接通
        int updated = sessionMapper.update(null,
                Wrappers.<VideoCallSession>update()
                        .eq("call_id", callId)
                        .eq("status", curStatus)
                        .set("status", targetStatus)
                        .set("end_time", now)
                        .set("duration", setDuration));

        // 仅首个进入终态(updated>0)才发 CALL 消息；并发/重复 endCall 跳过
        if (updated > 0) {
            session.setStatus(targetStatus);
            session.setEndTime(now);
            session.setDuration(setDuration);
            sendCallEndMsg(session, targetStatus, setDuration, reason);
        }

        // 更新所有成员离开时间
        updateMemberLeaveTime(callId);

        log.info("[VideoCall] 结束通话: callId={}, userId={}, curStatus={}, setDuration={}s, updated={}",
                callId, userId, curStatus, setDuration, updated);
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void onTimeout(String callId) {
        VideoCallSession session = getByCallId(callId);
        if (session == null) {
            log.warn("[VideoCall] 超时判定：通话不存在 callId={}", callId);
            return;
        }

        // feat-call-group：群通话(scene=2)超时按「被邀请成员全未接」判定——检查 member 表无被邀请人
        // (role≠1) status=1 才置3。发起人建会即 status=1(已加入)，必须排除，否则全员未接时
        // 永远查到 caller 行不超时（im-review P0-1）
        Integer scene = session.getScene();
        if (scene != null && scene == 2) {
            // 字符串列名（单测环境无 lambda cache，与 queryMemberUserIds 一致）
            com.baomidou.mybatisplus.core.conditions.query.QueryWrapper<VideoCallMember> qw =
                    new com.baomidou.mybatisplus.core.conditions.query.QueryWrapper<>();
            qw.eq("call_id", callId)
              .eq("status", 1)
              .ne("role", 1); // 排除发起人（发起人建会即 status=1，不排除则全员未接永不超时）
            List<VideoCallMember> joined = memberMapper.selectList(qw);
            if (!joined.isEmpty()) {
                log.info("[VideoCall][Group] 超时判定：callId={} 有 {} 名被邀请成员已加入，不超时", callId, joined.size());
                return; // 有被邀请成员加入，不触发超时
            }
            // 全员未接：CAS status=0→3
            int updated = sessionMapper.update(null,
                    Wrappers.<VideoCallSession>update()
                            .eq("call_id", callId)
                            .eq("status", 0)
                            .set("status", 3)
                            .set("end_time", LocalDateTime.now()));
            if (updated > 0) {
                session.setStatus(3);
                sendGroupCallEndMsg(session, 3, 0, 3); // 未接来电 reason=3 超时
                // 发 173 结束信令给待接听被邀请人，停掉其来电页振铃（im-review P1-1；
                // 否则被邀端振铃到本地 30s 超时才 reject）
                sendGroupCallSignal(ImConstant.ClusterEventTypeConstant.GROUP_CALL_END, session, callId,
                        queryMemberUserIds(callId, 0), d -> d.put("duration", 0));
                log.info("[VideoCall][Group] 超时判定：callId={} 全员未接，置 status=3 并发未接来电消息+173停振铃信令", callId);
            }
            return;
        }

        // c2c（scene=1，原逻辑）：CAS 条件更新仅 status=0 才置未接来电
        int updated = sessionMapper.update(null,
                Wrappers.<VideoCallSession>update()
                        .eq("call_id", callId)
                        .eq("status", 0)
                        .set("status", 3) // 无人接听
                        .set("end_time", LocalDateTime.now()));
        if (updated > 0) {
            session.setStatus(3);
            // 发"未接来电"CALL 消息一条（单写 caller→callee，reason=3 超时）
            sendCallEndMsg(session, 3, 0, 3);
            log.info("[VideoCall] 超时判定：callId={} 离线未接，置 status=3 并发未接来电消息", callId);
        } else {
            log.info("[VideoCall] 超时判定：callId={} 已非呼叫中，忽略(CAS updated=0)", callId);
        }
    }

    @Override
    public VideoCallSession getCallDetail(String callId) {
        return getByCallId(callId);
    }

    @Override
    public List<VideoCallSession> getCallHistory(String userId, int page, int pageSize) {
        LambdaQueryWrapper<VideoCallSession> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(VideoCallSession::getCallerId, userId)
               .or()
               .eq(VideoCallSession::getCalleeId, userId)
               .orderByDesc(VideoCallSession::getCreateTime);

        Page<VideoCallSession> pageResult = sessionMapper.selectPage(
                new Page<>(page, pageSize), wrapper);
        return pageResult.getRecords();
    }

    /**
     * 主叫(发送方)会话列表 lastMessage 更新（不递增未读）。
     * 单写后 sendOneCallMsg 只对 toUserId(callee) 更新会话元数据+未读，
     * 主叫自己发起的通话未读本该为 0，但 lastMessage 需补更新让会话列表显示通话记录。
     */
    private void updateCallerChatListMeta(VideoCallSession session, String payload) {
        try {
            long now = System.currentTimeMillis();
            String chatId = ChatIdUtils.buildC2CChatId(ImConstant.DEFAULT_BIZ_TYPE,
                    ProtoConverterUtil.snowflakeStringToLong(session.getCallerId()),
                    ProtoConverterUtil.snowflakeStringToLong(session.getCalleeId()));
            chatListService.updateLastMessageOnly(
                    session.getCallerId(), chatId, session.getCallId(), session.getCalleeId(), now);
        } catch (Exception e) {
            // Redis 失败不影响主流程落库
            log.warn("[VideoCall] 更新主叫会话列表元数据失败: callId={}", session.getCallId(), e);
        }
    }

    /**
     * 更新通话所有成员的离开时间（endCall 终态/幂等分支共用）。
     */
    private void updateMemberLeaveTime(String callId) {
        LambdaQueryWrapper<VideoCallMember> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(VideoCallMember::getCallId, callId);
        List<VideoCallMember> members = memberMapper.selectList(wrapper);
        for (VideoCallMember member : members) {
            member.setLeaveTime(LocalDateTime.now());
            memberMapper.updateById(member);
        }
    }

    /**
     * feat-call-robustness-quality D3：事务提交后再发信令/终态消息。
     * 状态迁移在 @Transactional 内，若在事务内直接发 MQ，存在"事务回滚但信令已发"的窗口
     * （客户端退房而库里 status 未终态）。此处注册 afterCommit 回调；无事务上下文（单测直调）
     * 时退化为立即发送，行为与原实现一致。
     * 注：design 原方案是拆方法（Controller 层感知），实现时发现 Spring 自代理问题会使内部
     * 事务方法不生效、改 Controller 签名影响面大，改用 afterCommit（显式注册、事务语义等价），
     * 偏离已回写 design.md D3。
     */
    private void afterCommitOrNow(Runnable send) {
        if (org.springframework.transaction.support.TransactionSynchronizationManager.isSynchronizationActive()) {
            org.springframework.transaction.support.TransactionSynchronizationManager.registerSynchronization(
                    new org.springframework.transaction.support.TransactionSynchronization() {
                        @Override
                        public void afterCommit() {
                            try {
                                send.run();
                            } catch (Exception e) {
                                // specs「结束链路信令发送失败不静默」：异常记日志，不影响已提交的状态事务
                                log.warn("[VideoCall] 事务提交后发送信令/终态消息失败", e);
                            }
                        }
                    });
        } else {
            send.run();
        }
    }

    /**
     * 终态守卫（feat-call-robustness-quality D1）：对已终态（status≥2）会话的迟到请求
     * 抛明确业务码（Controller 映射为业务失败），不产生任何状态副作用。
     */
    private void assertCallNotTerminal(VideoCallSession session, String action) {
        Integer status = session.getStatus();
        if (status != null && status >= 2) {
            throw new XzllBusinessException(
                    "通话已结束，不能" + action + "：callId=" + session.getCallId() + ", status=" + status);
        }
    }

    /**
     * 发通话超时延迟消息（design D3）：initiateCall 时发 60s 延迟消息，
     * 到点由 VideoCallTimeoutConsumer 触发 onTimeout 兜底离线未接来电。
     */
    private void sendTimeoutDelayMessage(String callId) {
        afterCommitOrNow(() -> {
        try {
            ClusterEvent event = new ClusterEvent();
            event.setData(callId);
            event.setClusterEventType(ImConstant.ClusterEventTypeConstant.VIDEO_CALL_TIMEOUT);
            rocketMqProducerWrap.sendDelayClusterEvent(
                    ImConstant.TopicConstant.XZLL_VIDEOCALL_TOPIC, event, callId, 60);
        } catch (Exception e) {
            log.warn("[VideoCall] 发送通话超时延迟消息失败: callId={}", callId, e);
        }
        });
    }

    /**
     * 群通话终态消息（feat-call-group 2.9）：落 im_group_msg_record + 群消息广播链路下发。
     * 复用 GROUP_SEND_MSG(100) 通路（对齐 GroupSystemMsgServiceImpl 模式）：
     * 构造 GroupSendMsgAO(msgFormat=CALL_MSG) → ClusterEvent → RocketMQ → GroupMsgEventConsumer 落库 +
     * 离线推送 + 会话列表更新。chatId=groupId 体系（非 c2c buildC2CChatId）。
     * 未读语义（feat-call-robustness-quality 任务组6，design D7）：终态 CALL_MSG 随消息下发
     * 「免递增未读 userId 快照」= 发起人 + 已加入/曾加入成员(status∈{1,3})，消费侧按快照跳过未读递增。
     * 快照查询在 afterCommitOrNow 之前（事务内时点）执行，禁止消费侧反查 video_call_member（时点不一致）。
     */
    private void sendGroupCallEndMsg(VideoCallSession session, int status, int duration, Integer reason) {
        if (session == null || session.getGroupId() == null) {
            return;
        }
        // D7：事务内组装免递增快照（已加入 status∈{1,3} + 发起人），随消息下发
        List<String> noUnreadUserIds = new java.util.ArrayList<>(queryMemberUserIds(session.getCallId(), 1, 3));
        if (session.getCallerId() != null && !noUnreadUserIds.contains(session.getCallerId())) {
            noUnreadUserIds.add(session.getCallerId());
        }
        final List<String> finalNoUnread = java.util.Collections.unmodifiableList(noUnreadUserIds);
        afterCommitOrNow(() -> {
        try {
            String msgId = snowflakeIdService.generateSimpleMessageId();
            String payload = buildCallPayload(session, status, duration, reason);
            String chatId = ChatIdUtils.buildGroupChatId(
                    ImConstant.DEFAULT_BIZ_TYPE, Long.parseLong(session.getGroupId()));

            GroupSendMsgAO ao = new GroupSendMsgAO();
            ao.setMsgId(msgId);
            ao.setClientMsgId(msgId);
            ao.setGroupId(session.getGroupId());
            ao.setFromUserId(session.getCallerId()); // 发起人作为系统消息发送者
            ao.setMsgFormat(MsgFormatEnum.CALL_MSG.getCode());
            ao.setMsgContent(payload);
            ao.setMsgCreateTime(System.currentTimeMillis());
            ao.setChatId(chatId);
            ao.setNoUnreadUserIds(finalNoUnread); // 已加入成员（含发起人）不递增未读

            ClusterEvent event = new ClusterEvent();
            event.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);
            event.setData(JSONUtil.toJsonStr(ao));

            boolean ok = rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, event, chatId);
            log.info("[VideoCall][Group] 群通话终态消息广播{}: callId={}, groupId={}, status={}, duration={}",
                    ok ? "成功" : "失败", session.getCallId(), session.getGroupId(), status, duration);
        } catch (Exception e) {
            log.warn("[VideoCall][Group] 发送群通话终态消息失败: callId={}, status={}",
                    session.getCallId(), status, e);
        }
        });
    }

    /**
     * 通话终态发 CALL c2c 消息【单写一条 from=caller→to=callee】（feat-call-c2c-experience-03 治本）。
     * 与普通 c2c 单写模型对齐：c2c 拉取纯按 chatId 无方向过滤，A/B 双方靠同 chatId 都能拉到这条；
     * CALL_MSG 居中渲染不依赖方向，A/B 文案一致；未读只对 toUserId(callee) 递增自洽。
     * 单写后对 caller 补更新会话列表元数据（不递增未读），让主叫侧 lastMessage 也显示通话记录。
     * 复用 C2CSendMsgHandler 落库 + pushC2CMsg 在线推 + 离线 C2C_OFF_LINE_MSG event 补投（design D1/D2/D5）。
     */
    private void sendCallEndMsg(VideoCallSession session, int status, int duration, Integer reason) {
        if (session == null) {
            return;
        }
        afterCommitOrNow(() -> {
        try {
            String payload = buildCallPayload(session, status, duration, reason);
            sendOneCallMsg(session.getCallerId(), session.getCalleeId(), payload);
            // 主叫(发送方)会话列表 lastMessage 也更新（unread=0，自己发起的通话不该有未读）
            updateCallerChatListMeta(session, payload);
        } catch (Exception e) {
            log.warn("[VideoCall] 发送通话终态消息失败: callId={}, status={}", session.getCallId(), status, e);
        }
        });
    }

    /**
     * 程序化发一条 c2c 通话消息：落库 → 在线推接收方 → 离线则发离线补投 event。
     */
    private void sendOneCallMsg(String fromId, String toId, String content) {
        String msgId = snowflakeIdService.generateSimpleMessageId();
        String clientMsgId = UUID.randomUUID().toString();
        long now = System.currentTimeMillis();
        long fromLong = ProtoConverterUtil.snowflakeStringToLong(fromId);
        long toLong = ProtoConverterUtil.snowflakeStringToLong(toId);
        String chatId = ChatIdUtils.buildC2CChatId(ImConstant.DEFAULT_BIZ_TYPE, fromLong, toLong);

        // 1. 落库 + 会话列表 + 服务端ACK（复用 C2CSendMsgHandler）
        C2CSendMsgAO ao = new C2CSendMsgAO();
        ao.setClientMsgId(clientMsgId);
        ao.setMsgId(msgId);
        ao.setFromUserId(fromId);
        ao.setToUserId(toId);
        ao.setMsgFormat(MsgFormatEnum.CALL_MSG.getCode());
        ao.setMsgContent(content);
        ao.setMsgCreateTime(now);
        ao.setChatId(chatId);
        c2CSendMsgHandler.sendC2CMsgDeal(ao);

        // 2. 在线推接收方；离线（push=false）走 C2C_OFF_LINE_MSG event 补投
        C2CMsgPush push = C2CMsgPush.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(clientMsgId))
                .setMsgId(ProtoConverterUtil.snowflakeStringToLong(msgId))
                .setFrom(fromLong)
                .setTo(toLong)
                .setFormat(MsgFormatEnum.CALL_MSG.getCode())
                .setContent(content)
                .setTime(now)
                .build();
        boolean online;
        try {
            online = Boolean.TRUE.equals(grpcMessageService.pushC2CMsg(push).join());
        } catch (Exception e) {
            log.warn("[VideoCall] 通话消息在线推送异常，转离线补投: msgId={}, to={}", msgId, toId, e);
            online = false;
        }
        if (!online) {
            sendCallOffLineEvent(clientMsgId, msgId, fromId, toId, chatId, content, now);
        }
    }

    /**
     * 接收方离线：发 C2C_OFF_LINE_MSG event，由 C2CMsgEventConsumer → C2COffLineMsgHandler
     * 更新状态 + MobPush 补投 + 上线拉取（与客户端正常消息离线路径一致）。
     */
    private void sendCallOffLineEvent(String clientMsgId, String msgId, String fromId, String toId,
                                      String chatId, String content, long createTime) {
        C2COffLineMsgAO offLine = C2COffLineMsgAO.builder()
                .clientMsgId(clientMsgId)
                .fromUserId(fromId)
                .toUserId(toId)
                .msgStatus(MsgStatusEnum.MsgStatus.OFF_LINE.getCode())
                .msgContent(content)
                .msgFormat(MsgFormatEnum.CALL_MSG.getCode())
                .build();
        offLine.setMsgId(msgId);
        offLine.setChatId(chatId);
        offLine.setMsgCreateTime(createTime);
        ClusterEvent event = new ClusterEvent();
        event.setData(JSONUtil.toJsonStr(offLine));
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_OFF_LINE_MSG);
        rocketMqProducerWrap.sendClusterEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, event, msgId);
    }

    /**
     * 群通话信令广播（feat-call-group-signal 171/172/173）。
     * 复用 XZLL_GROUPMSG_TOPIC + GroupMsgBroadcastConsumer 通路（与 GROUP_SEND_MSG 同 topic，按 clusterEventType 分流）。
     * 关键：clusterEvent.data 带 targetUserIds（已加入/仍在线/曾加入成员），im-connect 不查 video_call_member 表，
     * 直接按 targetUserIds 子集逐个推 CallPush。
     * balanceId=群 chatId，保证同群信令进同一队列有序。
     */
    private void sendGroupCallSignal(int eventType, VideoCallSession session, String callId,
                                     List<String> targetUserIds, java.util.function.Consumer<Map<String, Object>> extra) {
        if (session == null || session.getGroupId() == null || targetUserIds == null || targetUserIds.isEmpty()) {
            return;
        }
        afterCommitOrNow(() -> {
        try {
            Map<String, Object> data = new LinkedHashMap<>();
            data.put("groupId", session.getGroupId());
            data.put("callId", callId);
            data.put("roomName", session.getRoomName());
            data.put("callerId", session.getCallerId());
            data.put("mediaType", session.getMediaType());
            data.put("targetUserIds", targetUserIds);
            if (extra != null) {
                extra.accept(data);
            }

            ClusterEvent event = new ClusterEvent();
            event.setClusterEventType(eventType);
            event.setData(JSONUtil.toJsonStr(data));
            String chatId = ChatIdUtils.buildGroupChatId(
                    ImConstant.DEFAULT_BIZ_TYPE, Long.parseLong(session.getGroupId()));

            boolean ok = rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, event, chatId);
            log.info("[VideoCall][Group] 信令广播{}: eventType={}, callId={}, targets={}, ok={}",
                    ok ? "成功" : "失败", eventType, callId, targetUserIds.size());
        } catch (Exception e) {
            log.warn("[VideoCall][Group] 信令广播失败: eventType={}, callId={}", eventType, callId, e);
        }
        });
    }

    /**
     * 查 call_id 下指定 status 集合的成员 userId 列表（字符串列名避免 lambda 缓存坑）。
     */
    private List<String> queryMemberUserIds(String callId, Integer... statuses) {
        com.baomidou.mybatisplus.core.conditions.query.QueryWrapper<VideoCallMember> qw =
                new com.baomidou.mybatisplus.core.conditions.query.QueryWrapper<>();
        qw.eq("call_id", callId);
        if (statuses != null && statuses.length > 0) {
            qw.in("status", java.util.Arrays.asList(statuses));
        }
        return memberMapper.selectList(qw).stream()
                .map(VideoCallMember::getUserId)
                .collect(java.util.stream.Collectors.toList());
    }

    /**
     * 通话结果 payload（客户端按 status/duration/reason 渲染文案）。
     */
    private String buildCallPayload(VideoCallSession session, int status, int duration, Integer reason) {
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("callId", session.getCallId());
        payload.put("status", status);
        payload.put("duration", duration);
        payload.put("mediaType", session.getMediaType());
        payload.put("callerId", session.getCallerId());
        payload.put("calleeId", session.getCalleeId());
        // 群通话带 groupId（c2c 不写该字段），客户端据此识别群通话场景渲染「群通话」前缀/补齐通话历史（feat-call-group 8）
        if (session.getGroupId() != null) {
            payload.put("groupId", session.getGroupId());
        }
        payload.put("endTime", System.currentTimeMillis());
        if (reason != null) {
            payload.put("reason", reason);
        }
        return JSONUtil.toJsonStr(payload);
    }

    // ======================= 群通话（feat-call-group，scene=2）=======================

    @Override
    @Transactional(rollbackFor = Exception.class)
    public VideoCallSession initiateGroupCall(String groupId, String callerId, List<String> memberIds, int mediaType) {
        // feat-call-group：校验发起人是群成员（spec「非群成员不能发起」），复用 selectGroupIdsByUserId
        List<String> callerGroupIds = imGroupMemberMapper.selectGroupIdsByUserId(callerId);
        if (callerGroupIds == null || !callerGroupIds.contains(groupId)) {
            throw new XzllBusinessException("非群成员，不能发起群通话：userId=" + callerId + ", groupId=" + groupId);
        }

        // feat-call-group D8：人数上限校验（含发起人）。视频≤9，语音≤16
        int limit = (mediaType == 2) ? 16 : 9; // 2=语音，其余(1=视频)按 9
        // 去重：被邀列表可能含发起人自己，实际参与人数 = 发起人 + 不含自己的被邀
        long inviteeCount = memberIds == null ? 0 : memberIds.stream().filter(id -> !id.equals(callerId)).count();
        int total = 1 + (int) inviteeCount;
        if (total > limit) {
            throw new XzllBusinessException(
                    "群" + (mediaType == 2 ? "语音" : "视频") + "通话人数超过上限（" + limit + " 人），当前 " + total + " 人");
        }

        String callId = snowflakeIdService.generateSimpleMessageId();
        String roomName = "room_" + callId;

        VideoCallSession session = new VideoCallSession();
        session.setCallId(callId);
        session.setCallerId(callerId);
        session.setCalleeId(null); // 群通话无单一被叫
        session.setGroupId(groupId);
        session.setRoomName(roomName);
        session.setMediaType(mediaType);
        session.setScene(2); // group
        session.setStatus(0); // 呼叫中
        session.setCreateTime(LocalDateTime.now());
        sessionMapper.insert(session);

        // 发起人 member：role=1 已加入
        VideoCallMember callerMember = new VideoCallMember();
        callerMember.setCallId(callId);
        callerMember.setUserId(callerId);
        callerMember.setRole(1);
        callerMember.setStatus(1);
        callerMember.setJoinTime(LocalDateTime.now());
        memberMapper.insert(callerMember);

        // 被邀请成员 member：role=2 待接听
        for (String memberId : memberIds) {
            if (memberId.equals(callerId)) {
                continue; // 不重复邀请自己
            }
            VideoCallMember m = new VideoCallMember();
            m.setCallId(callId);
            m.setUserId(memberId);
            m.setRole(2);
            m.setStatus(0);
            memberMapper.insert(m);
        }

        log.info("[VideoCall][Group] 发起群通话: callId={}, groupId={}, caller={}, invitees={}",
                callId, groupId, callerId, memberIds);

        // feat-call-group-signal：发起后广播 170 INVITE（data 带 inviteeUserIds/groupName/inviteeCount）。
        // inviteeUserIds = memberIds 去掉发起人自己；im-connect 消费侧按 inviteeUserIds ∩ 本机在线成员逐个推 CallPush。
        List<String> inviteeUserIds = new java.util.ArrayList<>();
        if (memberIds != null) {
            for (String mid : memberIds) {
                if (mid != null && !mid.equals(callerId)) {
                    inviteeUserIds.add(mid);
                }
            }
        }
        String groupName = null;
        try {
            com.xzll.common.pojo.dto.GroupDTO groupInfo = imGroupService.getGroupByGroupId(groupId);
            if (groupInfo != null) {
                groupName = groupInfo.getGroupName();
            }
        } catch (Exception e) {
            log.warn("[VideoCall][Group] 查群名失败，groupName 置空: groupId={}", groupId, e);
        }
        // 发起人昵称/头像（im-review P1-2：来电页展示"XX 邀请你加入群通话"，缺了会恒降级"用户"）
        String callerName = null;
        String callerAvatar = null;
        try {
            com.xzll.common.pojo.entity.ImUserDO caller = imUserMapper.selectOne(
                    new com.baomidou.mybatisplus.core.conditions.query.QueryWrapper<com.xzll.common.pojo.entity.ImUserDO>()
                            .eq("user_id", callerId));
            if (caller != null) {
                callerName = caller.getUserFullName() != null && !caller.getUserFullName().isEmpty()
                        ? caller.getUserFullName() : caller.getUserName();
                callerAvatar = caller.getHeadImage();
            }
        } catch (Exception e) {
            log.warn("[VideoCall][Group] 查发起人昵称/头像失败: callerId={}", callerId, e);
        }
        final String groupNameFinal = groupName;
        final String callerNameFinal = callerName;
        final String callerAvatarFinal = callerAvatar;
        final int invitedCount = inviteeUserIds.size();
        sendGroupCallSignal(ImConstant.ClusterEventTypeConstant.GROUP_CALL_INVITE, session, callId,
                inviteeUserIds, d -> {
                    d.put("inviteeUserIds", inviteeUserIds);
                    d.put("inviteeCount", invitedCount);
                    if (groupNameFinal != null) {
                        d.put("groupName", groupNameFinal);
                    }
                    if (callerNameFinal != null) {
                        d.put("callerName", callerNameFinal);
                    }
                    if (callerAvatarFinal != null) {
                        d.put("callerAvatar", callerAvatarFinal);
                    }
                });

        sendTimeoutDelayMessage(callId);
        return session;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void answerGroupCall(String callId, String userId) {
        // im-review P1：锁读守卫——普通快照读下守卫与 member 更新之间并发结束可提交
        // （TOCTOU：CAS eq(0) 不命中却仍置 member=1，终态 session 残留在线成员）。
        // FOR UPDATE 锁读看到最新提交且持锁到本事务提交，并发 endGroupCall 被串行化，窗口整体消除
        VideoCallSession session = getByCallIdForUpdate(callId);
        if (session == null) {
            throw new XzllBusinessException("通话不存在");
        }
        assertCallNotTerminal(session, "接听");
        // 首人加入 CAS session.status 0→1；后续加入 CAS(eq status=0) 不命中，只更新 member
        LocalDateTime now = LocalDateTime.now();
        int updated = sessionMapper.update(null,
                Wrappers.<VideoCallSession>update()
                        .eq("call_id", callId)
                        .eq("status", 0)
                        .set("status", 1)
                        .set("start_time", now));
        if (updated > 0) {
            session.setStatus(1);
            session.setStartTime(now);
        }

        // 更新本人 member 行 status 0→1（首人/后续都更新）
        LambdaQueryWrapper<VideoCallMember> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(VideoCallMember::getCallId, callId)
               .eq(VideoCallMember::getUserId, userId);
        VideoCallMember member = memberMapper.selectOne(wrapper);
        if (member != null && member.getStatus() != null && member.getStatus() == 0) {
            member.setStatus(1);
            member.setJoinTime(LocalDateTime.now());
            memberMapper.updateById(member);
        }
        // 成员加入不广播 171：成员进出画面由 LiveKit Participant 事件驱动（design D1 首版决策，
        // 信令用 CALL_PUSH type 下推会被客户端误当来电弹页；LiveKit 事件本就覆盖成员进出）
        log.info("[VideoCall][Group] 成员加入: callId={}, userId={}", callId, userId);
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void rejectGroupCall(String callId, String userId, int reason) {
        VideoCallSession session = getByCallIdForUpdate(callId);
        if (session == null) {
            throw new XzllBusinessException("通话不存在");
        }
        // feat-call-robustness-quality D1：终态守卫（锁读，同 answerGroupCall 的 TOCTOU 消除）
        assertCallNotTerminal(session, "拒绝");
        // 群通话单成员拒绝：只更新本人 member status 0→2 + reason，不动 session
        LambdaQueryWrapper<VideoCallMember> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(VideoCallMember::getCallId, callId)
               .eq(VideoCallMember::getUserId, userId);
        VideoCallMember member = memberMapper.selectOne(wrapper);
        if (member != null && member.getStatus() != null && member.getStatus() == 0) {
            member.setStatus(2);
            member.setReason(reason);
            memberMapper.updateById(member);
        }
        log.info("[VideoCall][Group] 成员拒绝: callId={}, userId={}, reason={}", callId, userId, reason);
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void endGroupCall(String callId, String userId) {
        VideoCallSession session = getByCallId(callId);
        if (session == null) {
            throw new XzllBusinessException("通话不存在");
        }
        int curStatus = session.getStatus();
        boolean isCaller = userId != null && userId.equals(session.getCallerId());

        if (curStatus == 0 && isCaller) {
            // ① 发起人在无人接听时取消：CAS status 0→2, duration=0
            LocalDateTime now = LocalDateTime.now();
            int updated = sessionMapper.update(null,
                    Wrappers.<VideoCallSession>update()
                            .eq("call_id", callId)
                            .eq("status", 0)
                            .set("status", 2)
                            .set("end_time", now)
                            .set("duration", 0));
            if (updated > 0) {
                session.setStatus(2);
                session.setDuration(0);
                // feat-call-robustness-quality D2：取消时收尾发起人自己的 member 行（role=1），
                // 不留 status=1 残留（specs「发起人在无人接听时取消」AND 发起人 member 行收尾为 3）
                memberMapper.update(null,
                        Wrappers.<VideoCallMember>update()
                                .eq("call_id", callId)
                                .eq("role", 1)
                                .eq("status", 1)
                                .set("status", 3)
                                .set("leave_time", now));
                sendGroupCallEndMsg(session, 2, 0, 1); // 已取消 reason=1
                // 发 173 结束信令给待接听被邀请人，停掉其来电页振铃（im-review P1-1）
                sendGroupCallSignal(ImConstant.ClusterEventTypeConstant.GROUP_CALL_END, session, callId,
                        queryMemberUserIds(callId, 0), d -> d.put("duration", 0));
                log.info("[VideoCall][Group] 发起人取消: callId={}, updated={}（含 173 停振铃信令）", callId, updated);
            }
            return;
        }

        if (curStatus == 1) {
            if (isCaller) {
                // ③ 主持人结束：直接 CAS session.status 1→2 + 批量 member status=1→3
                LocalDateTime now = LocalDateTime.now();
                int updated = sessionMapper.update(null,
                        Wrappers.<VideoCallSession>update()
                                .eq("call_id", callId)
                                .eq("status", 1)
                                .set("status", 2)
                                .set("end_time", now)
                                .set("duration", session.getStartTime() == null ? 0
                                        : (int) java.time.Duration.between(session.getStartTime(), now).getSeconds()));
                if (updated > 0) {
                    int dur = session.getStartTime() == null ? 0
                            : (int) java.time.Duration.between(session.getStartTime(), now).getSeconds();
                    batchLeaveOnlineMembers(callId);
                    session.setStatus(2);
                    session.setDuration(dur);
                    sendGroupCallEndMsg(session, 2, dur, null); // 正常结束无 reason
                    // feat-call-group-signal：主持人结束广播 173（targetUserIds=所有曾加入成员，通知全员退出房间）
                    List<String> everJoined = queryMemberUserIds(callId, 1, 3);
                    final int finalDur = dur;
                    sendGroupCallSignal(ImConstant.ClusterEventTypeConstant.GROUP_CALL_END, session, callId,
                            everJoined, d -> d.put("duration", finalDur));
                    log.info("[VideoCall][Group] 主持人结束: callId={}", callId);
                }
            } else {
                // ② 已加入成员挂断：先当前读(FOR UPDATE)锁定全部在线成员行，再置本人离开，
                //   以锁定快照判全员离开（im-review P1-3：两人同时挂断时，普通快照读互相看不到
                //   对方未提交的 1→3，双双误判"仍有人在线"，通话永久卡 status=1 且无兜底。
                //   FOR UPDATE 使并发挂断在锁上串行化，后到者看到前者已置 3，正确判定归零）
                LambdaQueryWrapper<VideoCallMember> lockWrapper = new LambdaQueryWrapper<>();
                lockWrapper.eq(VideoCallMember::getCallId, callId)
                           .eq(VideoCallMember::getStatus, 1)
                           .last("FOR UPDATE");
                List<VideoCallMember> onlineMembers = new java.util.ArrayList<>(memberMapper.selectList(lockWrapper));

                VideoCallMember self = onlineMembers.stream()
                        .filter(m -> userId.equals(m.getUserId()))
                        .findFirst().orElse(null);
                if (self != null) {
                    self.setStatus(3);
                    self.setLeaveTime(LocalDateTime.now());
                    memberMapper.updateById(self);
                    onlineMembers.remove(self);
                }
                if (onlineMembers.isEmpty()) {
                    LocalDateTime now = LocalDateTime.now();
                    int updated = sessionMapper.update(null,
                            Wrappers.<VideoCallSession>update()
                                    .eq("call_id", callId)
                                    .eq("status", 1)
                                    .set("status", 2)
                                    .set("end_time", now)
                                    .set("duration", session.getStartTime() == null ? 0
                                            : (int) java.time.Duration.between(session.getStartTime(), now).getSeconds()));
                    if (updated > 0) {
                        int dur = session.getStartTime() == null ? 0
                                : (int) java.time.Duration.between(session.getStartTime(), now).getSeconds();
                        session.setStatus(2);
                        session.setDuration(dur);
                        sendGroupCallEndMsg(session, 2, dur, null); // 正常结束无 reason
                        // feat-call-group-signal：最后一人离开广播 173（targetUserIds=所有曾加入成员）
                        List<String> everJoined = queryMemberUserIds(callId, 1, 3);
                        final int finalDur = dur;
                        sendGroupCallSignal(ImConstant.ClusterEventTypeConstant.GROUP_CALL_END, session, callId,
                                everJoined, d -> d.put("duration", finalDur));
                        log.info("[VideoCall][Group] 最后一人离开，通话结束: callId={}", callId);
                    }
                } else {
                    // 成员挂断不广播 172：同 171，成员进出由 LiveKit Participant 事件驱动（design D1 首版决策）
                    log.info("[VideoCall][Group] 成员离开，仍有 {} 人在线: callId={}", onlineMembers.size(), callId);
                }
            }
        }
    }

    /**
     * 批量置所有在线(status=1)成员为已离开(3) + leave_time（主持人结束时用）。
     */
    /**
     * 增补：通话中追加邀请（主持人拉人，specs「通话中追加邀请」，tasks 10.2）。
     * 校验链：scene=2 + status=1 + 发起人 + 去重 + 人数上限（member 表总行数口径）。
     * 新成员插 member(role=2,status=0) 后复用 170 广播（与首拨邀请同一信令，被邀端零改动）。
     */
    @Override
    public void inviteMoreToGroupCall(String callId, String callerId, List<String> newMemberIds) {
        VideoCallSession session = getByCallId(callId);
        if (session == null) {
            throw new XzllBusinessException("通话不存在");
        }
        if (session.getScene() == null || session.getScene() != 2) {
            throw new XzllBusinessException("非群通话不支持追加邀请");
        }
        if (session.getStatus() == null || session.getStatus() != 1) {
            throw new XzllBusinessException("通话不在进行中，不能追加邀请");
        }
        if (!callerId.equals(session.getCallerId())) {
            throw new XzllBusinessException("只有发起人可以追加邀请：callId=" + callId + ", userId=" + callerId);
        }

        // 现有 member 全量（去重 + 上限都用总行数口径：已离开成员也占名额，防反复拉人突破上限）
        LambdaQueryWrapper<VideoCallMember> allWrapper = new LambdaQueryWrapper<>();
        allWrapper.eq(VideoCallMember::getCallId, callId);
        List<VideoCallMember> existing = memberMapper.selectList(allWrapper);
        java.util.Set<String> existingUserIds = new java.util.HashSet<>();
        for (VideoCallMember m : existing) {
            existingUserIds.add(m.getUserId());
        }

        // 去重口径：仅「在线(status=1)」跳过——已离开/未接/已拒绝的老成员允许重新邀请
        // （冒烟实锤：成员离开后主持人再邀请被"全部已在本通话"静默跳过，无法拉回）
        java.util.Set<String> onlineUserIds = new java.util.HashSet<>();
        for (VideoCallMember m : existing) {
            if (m.getStatus() != null && m.getStatus() == 1) {
                onlineUserIds.add(m.getUserId());
            }
        }
        List<String> toInvite = new java.util.ArrayList<>();
        if (newMemberIds != null) {
            for (String mid : newMemberIds) {
                if (mid != null && !mid.equals(callerId) && !onlineUserIds.contains(mid) && !toInvite.contains(mid)) {
                    toInvite.add(mid);
                }
            }
        }
        if (toInvite.isEmpty()) {
            log.info("[VideoCall][Group] 追加邀请无新成员（全部已在本通话），跳过: callId={}", callId);
            return;
        }

        // 人数上限：member 总行数 + 新增 ≤ 上限（视频 9/语音 16）
        int limit = (session.getMediaType() != null && session.getMediaType() == 2) ? 16 : 9;
        if (existing.size() + toInvite.size() > limit) {
            throw new XzllBusinessException("追加后人数超过上限（" + limit + " 人），当前 "
                    + existing.size() + " 人，追加 " + toInvite.size() + " 人");
        }

        // 新成员须在群内
        for (String mid : toInvite) {
            List<String> groupIds = imGroupMemberMapper.selectGroupIdsByUserId(mid);
            if (groupIds == null || !groupIds.contains(session.getGroupId())) {
                throw new XzllBusinessException("成员不在群内，不能追加邀请：userId=" + mid);
            }
        }

        // 写 member：新成员插行；老成员（已离开/未接/已拒绝）重置回待接听后复用原行
        for (String mid : toInvite) {
            if (existingUserIds.contains(mid)) {
                memberMapper.update(null,
                        Wrappers.<VideoCallMember>update()
                                .eq("call_id", callId)
                                .eq("user_id", mid)
                                .set("status", 0)
                                .set("reason", null));
            } else {
                VideoCallMember m = new VideoCallMember();
                m.setCallId(callId);
                m.setUserId(mid);
                m.setRole(2);
                m.setStatus(0);
                memberMapper.insert(m);
            }
        }

        // 170 邀请广播（复用首拨链路：data 带 groupName/callerName/callerAvatar，被邀端零改动）
        String groupName = null;
        try {
            com.xzll.common.pojo.dto.GroupDTO groupInfo = imGroupService.getGroupByGroupId(session.getGroupId());
            if (groupInfo != null) {
                groupName = groupInfo.getGroupName();
            }
        } catch (Exception e) {
            log.warn("[VideoCall][Group] 追加邀请查群名失败: groupId={}", session.getGroupId(), e);
        }
        String callerName = null;
        String callerAvatar = null;
        try {
            com.xzll.common.pojo.entity.ImUserDO caller = imUserMapper.selectOne(
                    new com.baomidou.mybatisplus.core.conditions.query.QueryWrapper<com.xzll.common.pojo.entity.ImUserDO>()
                            .eq("user_id", callerId));
            if (caller != null) {
                callerName = caller.getUserFullName() != null && !caller.getUserFullName().isEmpty()
                        ? caller.getUserFullName() : caller.getUserName();
                callerAvatar = caller.getHeadImage();
            }
        } catch (Exception e) {
            log.warn("[VideoCall][Group] 追加邀请查发起人昵称/头像失败: callerId={}", callerId, e);
        }
        final String groupNameFinal = groupName;
        final String callerNameFinal = callerName;
        final String callerAvatarFinal = callerAvatar;
        final List<String> inviteeUserIds = toInvite;
        final int invitedCount = toInvite.size();
        sendGroupCallSignal(ImConstant.ClusterEventTypeConstant.GROUP_CALL_INVITE, session, callId,
                inviteeUserIds, d -> {
                    d.put("inviteeUserIds", inviteeUserIds);
                    d.put("inviteeCount", invitedCount);
                    if (groupNameFinal != null) {
                        d.put("groupName", groupNameFinal);
                    }
                    if (callerNameFinal != null) {
                        d.put("callerName", callerNameFinal);
                    }
                    if (callerAvatarFinal != null) {
                        d.put("callerAvatar", callerAvatarFinal);
                    }
                });
        log.info("[VideoCall][Group] 追加邀请: callId={}, caller={}, newInvitees={}", callId, callerId, toInvite);
    }

    private void batchLeaveOnlineMembers(String callId) {
        LambdaQueryWrapper<VideoCallMember> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(VideoCallMember::getCallId, callId).eq(VideoCallMember::getStatus, 1);
        List<VideoCallMember> online = memberMapper.selectList(wrapper);
        LocalDateTime now = LocalDateTime.now();
        for (VideoCallMember m : online) {
            m.setStatus(3);
            m.setLeaveTime(now);
            memberMapper.updateById(m);
        }
    }

    /**
     * 锁读会话（FOR UPDATE）：守卫用——看到最新已提交状态，且行锁持有至事务提交，
     * 使并发结束/取消与本方法串行化，消除「守卫通过后并发终态仍写 member」的 TOCTOU。
     */
    private VideoCallSession getByCallIdForUpdate(String callId) {
        // 字符串列名（单测环境无 lambda cache，与 queryMemberUserIds 一致）
        com.baomidou.mybatisplus.core.conditions.query.QueryWrapper<VideoCallSession> qw =
                new com.baomidou.mybatisplus.core.conditions.query.QueryWrapper<>();
        qw.eq("call_id", callId).last("FOR UPDATE");
        return sessionMapper.selectOne(qw);
    }

    private VideoCallSession getByCallId(String callId) {
        LambdaQueryWrapper<VideoCallSession> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(VideoCallSession::getCallId, callId);
        return sessionMapper.selectOne(wrapper);
    }
}
