package com.xzll.business.service.impl;

import cn.hutool.json.JSONObject;
import cn.hutool.json.JSONUtil;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mysql.VideoCallMember;
import com.xzll.business.entity.mysql.VideoCallSession;
import com.xzll.business.handler.c2c.C2CSendMsgHandler;
import com.xzll.business.mapper.VideoCallMemberMapper;
import com.xzll.business.mapper.VideoCallSessionMapper;
import com.xzll.business.service.ChatListService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.exception.XzllBusinessException;
import com.xzll.common.grpc.GrpcMessageService;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.util.msgId.SnowflakeIdService;
import com.xzll.grpc.C2CMsgPush;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.List;
import java.util.concurrent.CompletableFuture;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;

/**
 * VideoCallServiceImpl 单测。
 *
 * fix-call-initiate-link：发起链路契约（callId 纯数字 + createTime 非 null + 各终态 status 迁移 + 终态守卫）。
 * feat-call-c2c-experience 1.3/1.4：终态（reject/end）发 CALL c2c 消息（单写一条 caller→callee，A/B 靠 chatId 双向可见）；
 *   非终态（initiate/answer）不发。
 * feat-call-c2c-experience-03（取证发现的两个 bug 修复）：
 *   - endCall 按 status 分支：curStatus==0(未接通)→status2/强制duration0/reason1("已取消")；curStatus==1(通话中)→status2/客户端duration；
 *     curStatus>=2(终态)→幂等不发。CAS .eq(status,curStatus) 钉死读到状态。
 *   - answerCall 加 CAS .eq(status,0)，与 endCall/onTimeout/rejectCall 的 status=0 迁移互斥（闭合状态机）。
 *   - sendCallEndMsg 单写治本（去 callee→caller 那条）+ caller 会话列表 lastMessage 更新(不递增未读)。
 */
@ExtendWith(MockitoExtension.class)
class VideoCallServiceImplTest {

    @Mock
    private VideoCallSessionMapper sessionMapper;

    @Mock
    private VideoCallMemberMapper memberMapper;

    @Mock
    private SnowflakeIdService snowflakeIdService;

    @Mock
    private C2CSendMsgHandler c2CSendMsgHandler;

    @Mock
    private GrpcMessageService grpcMessageService;

    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Mock
    private ChatListService chatListService;

    @Mock
    private com.xzll.business.mapper.ImGroupMemberMapper imGroupMemberMapper;

    @Mock
    private com.xzll.business.service.ImGroupService imGroupService;

    @Mock
    private com.xzll.business.mapper.ImUserMapper imUserMapper;

    @InjectMocks
    private VideoCallServiceImpl service;

    @BeforeEach
    void setUp() {
        // 通话终态发消息时生成 msgId；lenient 避免非发消息用例的 unnecessary-stub 报错
        lenient().when(snowflakeIdService.generateSimpleMessageId()).thenReturn("123456789012345");
        // 在线推送默认成功（接收方在线）；离线用例单独覆盖
        lenient().when(grpcMessageService.pushC2CMsg(any(C2CMsgPush.class)))
                .thenReturn(CompletableFuture.completedFuture(Boolean.TRUE));
        // CAS 条件更新默认首个成功（updated=1）；并发/终态用例单独覆盖为 0
        lenient().when(sessionMapper.update(any(), any())).thenReturn(1);
        // feat-call-group：默认 callerId=1001 是 group_1 成员（非群成员用例单独覆盖为不在群）
        lenient().when(imGroupMemberMapper.selectGroupIdsByUserId("1001")).thenReturn(List.of("group_1"));
        // feat-call-group-signal：默认查群名返回带名字的 GroupDTO（170 INVITE data 带 groupName）
        lenient().when(imGroupService.getGroupByGroupId("group_1")).thenReturn(groupDto("技术交流群"));
    }

    // ===== fix-call-initiate-link：发起链路契约 =====

    @Test
    void initiateCall_returnsNumericCallIdAndNonNullCreateTime() {
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("123456789012345");

        VideoCallSession s = service.initiateCall("1001", "1002", 1);

        assertEquals("123456789012345", s.getCallId());
        assertTrue(s.getCallId().matches("\\d+"), "callId 必须是纯数字字符串");
        assertNotNull(s.getCreateTime(), "createTime 必须非 null");
        assertEquals(0, s.getStatus());
    }

    // ===== answerCall：CAS .eq(status,0) 闭合状态机 =====

    // answer CAS 成功(0→1) + startTime
    @Test
    void answerCall_casSuccess_setsStatus1AndStartTime() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);

        service.answerCall("123", "1002");

        assertEquals(1, session.getStatus());
        assertNotNull(session.getStartTime());
        verify(sessionMapper).update(any(), any()); // CAS update，不再用 updateById
    }

    // answer CAS 失败（被 endCall/onTimeout/rejectCall 抢先置终态）→ 幂等忽略，不改 status
    @Test
    void answerCall_casLost_keepsStatusAndIdempotent() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(sessionMapper.update(any(), any())).thenReturn(0); // CAS 失败

        service.answerCall("123", "1002");

        assertEquals(0, session.getStatus(), "CAS 失败不应改 status");
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    @Test
    void answerCall_unknownCall_throws() {
        assertThrows(XzllBusinessException.class, () -> service.answerCall("nope", "u"));
    }

    // ===== endCall：按 status 分支（feat-call-c2c-experience-03）=====

    // curStatus==1（通话中）→ status=2 + 服务端按 start_time 计算 duration（feat-call-robustness-quality D4
    // 计时口径统一，不再信客户端传值）+ 无 reason + 发 1 条
    @Test
    void endCall_status1_normalEnd_serverComputedDuration() {
        VideoCallSession session = session("123", 1);
        session.setStartTime(LocalDateTime.now().minusSeconds(60));
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 999); // 客户端传 999，服务端忽略

        assertEquals(2, session.getStatus());
        assertTrue(session.getDuration() >= 59 && session.getDuration() <= 61,
                "duration 应为服务端按 start_time 计算的约 60s，实际=" + session.getDuration());
        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(any(C2CSendMsgAO.class));
    }

    // curStatus==0（未接通取消）→ status=2 + 强制 duration=0（不信客户端）+ reason=1
    @Test
    void endCall_status0_cancel_forcesDurationZero() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 99); // 客户端传 99

        assertEquals(2, session.getStatus());
        assertEquals(0, session.getDuration(), "未接通取消强制 duration=0，不信客户端传值");
    }

    // 关键：未接通取消传非0 duration，落库仍0 → 客户端 getCallSummary "已取消"（钉死 bug1 兜底）
    @Test
    void endCall_status0_sendsCancelledCallMessage() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 5);

        // 单写：发 1 条 CALL 消息（payload status=2 duration=0 reason=1 → 客户端"已取消"）
        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(any(C2CSendMsgAO.class));
    }

    // curStatus==4（已拒绝）→ 走 else 分支，不调 update 不发消息（终态守卫；用 status 不用 start_time）
    @Test
    void endCall_status4_afterReject_keepsTerminal() {
        VideoCallSession session = session("123", 4); // 已拒接（start_time 仍 NULL，但用 status 判定不误判）
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 0);

        assertEquals(4, session.getStatus(), "拒接终态(4)不应被 endCall 覆盖");
        verify(sessionMapper, never()).update(any(), any()); // 走 else 不调 update
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    // curStatus==3（已超时）→ 走 else 分支不发消息
    @Test
    void endCall_status3_afterTimeout_keepsTerminal() {
        VideoCallSession session = session("123", 3);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 0);

        assertEquals(3, session.getStatus());
        verify(sessionMapper, never()).update(any(), any());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    // curStatus==2（已结束）→ 走 else 幂等
    @Test
    void endCall_status2_alreadyEnded_idempotent() {
        VideoCallSession session = session("123", 2);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 0);

        assertEquals(2, session.getStatus());
        verify(sessionMapper, never()).update(any(), any());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    // CAS 失败（读到 status=0 但并发被 answerCall 置1）→ 不发消息，幂等
    @Test
    void endCall_casLost_sendsNoMessage() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());
        when(sessionMapper.update(any(), any())).thenReturn(0); // CAS 失败

        service.endCall("123", "1001", 0);

        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    @Test
    void endCall_unknownCall_throws() {
        assertThrows(XzllBusinessException.class, () -> service.endCall("nope", "u", 0));
    }

    // ===== rejectCall：CAS status=0，单写发 1 条 =====

    @Test
    void rejectCall_manualReject_setsStatus4() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectOne(any())).thenReturn(null);

        service.rejectCall("123", "1002", 1);

        assertEquals(4, session.getStatus());
    }

    @Test
    void rejectCall_timeout_setsStatus3() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectOne(any())).thenReturn(null);

        service.rejectCall("123", "1002", 3);

        assertEquals(3, session.getStatus(), "超时应落 status=3（无人接听），与手动拒接 4 区分");
    }

    @Test
    void rejectCall_casLost_sendsNoCallMessage() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectOne(any())).thenReturn(null);
        when(sessionMapper.update(any(), any())).thenReturn(0);

        service.rejectCall("123", "1002", 1);

        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    @Test
    void rejectCall_unknownCall_throws() {
        assertThrows(XzllBusinessException.class, () -> service.rejectCall("nope", "u", 1));
    }

    // ===== sendCallEndMsg 单写治本：每终态只发 1 条（非 2 条）=====

    @Test
    void rejectCall_manualReject_sendsSingleCallMessage() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectOne(any())).thenReturn(null);

        service.rejectCall("123", "1002", 1);

        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(any(C2CSendMsgAO.class));
    }

    @Test
    void endCall_normalEnd_sendsSingleCallMessage() {
        VideoCallSession session = session("123", 1);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 60);

        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(any(C2CSendMsgAO.class));
    }

    // 拒接(4)后补发 endCall：reject 发1条 + endCall(走else)发0条 = 共1条，不重复
    @Test
    void endCall_afterReject_doesNotDuplicateCallMessage() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectOne(any())).thenReturn(null);
        when(memberMapper.selectList(any())).thenReturn(List.of());
        when(sessionMapper.update(any(), any())).thenReturn(1); // reject CAS 成功

        service.rejectCall("123", "1002", 1); // status→4，发 1 条
        // 此时 session.status 已被 rejectCall 置 4
        service.endCall("123", "1001", 0);    // curStatus=4 走 else 不发

        assertEquals(4, session.getStatus());
        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(any(C2CSendMsgAO.class));
    }

    // 双方并发挂断：第一个 endCall(status=1)发1条，第二个 CAS 失败不发（共1条非2条）
    @Test
    void endCall_concurrentSecond_sendsNoDuplicate() {
        VideoCallSession session = session("123", 1);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());
        when(sessionMapper.update(any(), any())).thenReturn(1, 0); // 第1次成功，第2次并发失败

        service.endCall("123", "1001", 60);
        service.endCall("123", "1002", 60); // 对端并发挂断，CAS 失败

        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(any(C2CSendMsgAO.class));
    }

    // ===== caller 会话列表 lastMessage 更新（单写配套，不递增未读）=====

    // 终态发消息后，对 caller 调 updateLastMessageOnly（让主叫会话列表也显示通话记录）
    @Test
    void endCall_updatesCallerChatListMetaWithoutUnread() {
        VideoCallSession session = session("123", 1);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 60);

        verify(chatListService, times(1)).updateLastMessageOnly(
                eq("1001"), anyString(), anyString(), anyString(), anyLong());
    }

    @Test
    void rejectCall_updatesCallerChatListMetaWithoutUnread() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectOne(any())).thenReturn(null);

        service.rejectCall("123", "1002", 1);

        verify(chatListService, times(1)).updateLastMessageOnly(
                eq("1001"), anyString(), anyString(), anyString(), anyLong());
    }

    // ===== 非终态不发 CALL 消息 =====

    @Test
    void answerCall_nonTerminal_sendsNoCallMessage() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);

        service.answerCall("123", "1002");

        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    // ===== 离线补投：单写后只对 callee(toId) 离线发 1 个 event =====

    @Test
    void rejectCall_calleeOffline_triggersSingleOfflineEvent() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectOne(any())).thenReturn(null);
        when(grpcMessageService.pushC2CMsg(any(C2CMsgPush.class)))
                .thenReturn(CompletableFuture.completedFuture(Boolean.FALSE));

        service.rejectCall("123", "1002", 1);

        // 单写1条消息，接收方离线 → 1 个离线 event（非2个）
        verify(rocketMqProducerWrap, times(1)).sendClusterEvent(anyString(), any(), anyString());
    }

    // ===== initiateCall 发 60s 延迟消息 =====

    @Test
    void initiateCall_sendsTimeoutDelayMessage() {
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("123456789012345");

        service.initiateCall("1001", "1002", 1);

        verify(rocketMqProducerWrap).sendDelayClusterEvent(anyString(), any(), anyString(), eq(60));
    }

    // ===== onTimeout：CAS status=0，单写发 1 条 =====

    @Test
    void onTimeout_status0_setsStatus3AndSendsMissedCall() {
        VideoCallSession session = session("123", 0);
        when(sessionMapper.selectOne(any())).thenReturn(session);

        service.onTimeout("123");

        assertEquals(3, session.getStatus());
        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(any(C2CSendMsgAO.class));
        // onTimeout 也走 sendCallEndMsg 单写，触发 caller 会话列表更新（与 endCall/rejectCall 对称）
        verify(chatListService, times(1)).updateLastMessageOnly(
                eq("1001"), anyString(), anyString(), anyString(), anyLong());
    }

    @Test
    void onTimeout_status1_ignored() {
        VideoCallSession session = session("123", 1);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(sessionMapper.update(any(), any())).thenReturn(0);

        service.onTimeout("123");

        assertEquals(1, session.getStatus());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    @Test
    void onTimeout_status2_ignored() {
        VideoCallSession session = session("123", 2);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(sessionMapper.update(any(), any())).thenReturn(0);

        service.onTimeout("123");

        assertEquals(2, session.getStatus());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    @Test
    void onTimeout_status3_idempotent() {
        VideoCallSession session = session("123", 3);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(sessionMapper.update(any(), any())).thenReturn(0);

        service.onTimeout("123");

        assertEquals(3, session.getStatus());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    @Test
    void onTimeout_status4_ignored() {
        VideoCallSession session = session("123", 4);
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(sessionMapper.update(any(), any())).thenReturn(0);

        service.onTimeout("123");

        assertEquals(4, session.getStatus());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    @Test
    void onTimeout_unknownCall_ignored() {
        service.onTimeout("nope");
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    private VideoCallSession session(String callId, int status) {
        VideoCallSession s = new VideoCallSession();
        s.setCallId(callId);
        s.setCallerId("1001");
        s.setCalleeId("1002");
        s.setMediaType(1);
        s.setStatus(status);
        return s;
    }

    private com.xzll.common.pojo.dto.GroupDTO groupDto(String groupName) {
        com.xzll.common.pojo.dto.GroupDTO g = new com.xzll.common.pojo.dto.GroupDTO();
        g.setGroupName(groupName);
        return g;
    }

    private com.xzll.common.pojo.entity.ImUserDO userDo(String userId, String fullName, String headImage) {
        com.xzll.common.pojo.entity.ImUserDO u = new com.xzll.common.pojo.entity.ImUserDO();
        u.setUserId(userId);
        u.setUserFullName(fullName);
        u.setHeadImage(headImage);
        return u;
    }

    // ===== feat-call-group：群通话发起与成员邀请 =====

    // 发起群通话：写 session(scene=2, callee_id 空, group_id 填) + 批量写 member(发起人1条role1已加入 + N条被叫role2待接听) + 发60s延迟
    @Test
    void initiateGroupCall_createsSessionAndBatchMembers() {
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("999000111222333");

        VideoCallSession s = service.initiateGroupCall("group_1", "1001", List.of("1002", "1003", "1004"), 1);

        assertEquals("999000111222333", s.getCallId());
        assertEquals("group_1", s.getGroupId());
        assertEquals(2, s.getScene(), "群通话 scene=2");
        assertEquals(0, s.getStatus());
        assertNull(s.getCalleeId(), "群通话无单一被叫，calleeId 为空");
        assertEquals("room_999000111222333", s.getRoomName());
        // 发起人1条 + 3个被叫 = 4条 member
        verify(memberMapper, times(4)).insert(any(VideoCallMember.class));
        // 发 60s 延迟超时消息
        verify(rocketMqProducerWrap).sendDelayClusterEvent(anyString(), any(), anyString(), eq(60));
    }

    // feat-call-group-signal：发起后广播 170 INVITE，data 带 inviteeUserIds(去掉发起人)/groupName/inviteeCount
    @Test
    void initiateGroupCall_broadcasts170InviteWithData() {
        // groupId 用数字雪花串（sendGroupCallSignal 内部 Long.parseLong 求 balanceId）
        String groupId = "9001";
        when(imGroupMemberMapper.selectGroupIdsByUserId("1001")).thenReturn(List.of(groupId));
        when(imGroupService.getGroupByGroupId(groupId)).thenReturn(groupDto("技术交流群"));
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("999000111222333");
        // im-review P1-2：170 data 须带发起人昵称/头像，否则来电页恒降级显示"用户"
        when(imUserMapper.selectOne(any())).thenReturn(userDo("1001", "张三", "https://avatar/a.png"));

        service.initiateGroupCall(groupId, "1001", List.of("1002", "1003", "1004"), 1);

        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap, times(1)).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), anyString());
        ClusterEvent event = captor.getValue();
        assertEquals(ImConstant.ClusterEventTypeConstant.GROUP_CALL_INVITE, event.getClusterEventType(),
                "发起群通话发 170 INVITE 事件");
        cn.hutool.json.JSONObject data = JSONUtil.parseObj(event.getData());
        assertEquals(groupId, data.getStr("groupId"));
        assertEquals("999000111222333", data.getStr("callId"));
        assertEquals("技术交流群", data.getStr("groupName"));
        assertEquals(3, data.getInt("inviteeCount"), "inviteeCount=被邀请人数(不含发起人)");
        assertEquals("张三", data.getStr("callerName"), "来电页展示发起人昵称（P1-2）");
        assertEquals("https://avatar/a.png", data.getStr("callerAvatar"), "来电页展示发起人头像（P1-2）");
        List<String> invitees = data.getJSONArray("inviteeUserIds").toList(String.class);
        assertEquals(List.of("1002", "1003", "1004"), invitees, "inviteeUserIds 不含发起人自己");
    }

    @Test
    void initiateGroupCall_returnsNonNullCreateTime() {
        VideoCallSession s = service.initiateGroupCall("group_1", "1001", List.of("1002"), 2);
        assertNotNull(s.getCreateTime());
    }

    // ===== feat-call-group：非群成员不能发起群通话（spec「非群成员不能发起」）=====

    // 发起人不在群内 → 拒绝，不建 session/member
    @Test
    void initiateGroupCall_callerNotInGroup_rejected() {
        // 覆盖 setUp 默认：1001 不在 group_1（只在 group_other）
        when(imGroupMemberMapper.selectGroupIdsByUserId("1001")).thenReturn(List.of("group_other"));
        assertThrows(XzllBusinessException.class,
                () -> service.initiateGroupCall("group_1", "1001", List.of("1002"), 1),
                "非群成员不能对该群发起群通话");
        verify(sessionMapper, never()).insert(any());
        verify(memberMapper, never()).insert(any());
    }

    // 发起人在群内 → 通过
    @Test
    void initiateGroupCall_callerInGroup_ok() {
        VideoCallSession s = service.initiateGroupCall("group_1", "1001", List.of("1002"), 1);
        assertEquals(0, s.getStatus(), "群成员正常建立群通话");
    }

    // ===== feat-call-group D8：人数上限校验（视频≤9 含发起人，语音≤16）=====

    // 群视频：发起人 + 9 被邀 = 10 人 > 9 上限 → 拒绝
    @Test
    void initiateGroupCall_videoOver9_rejected() {
        List<String> nineInvitees = java.util.stream.IntStream.rangeClosed(1002, 1010)
                .mapToObj(String::valueOf).collect(java.util.stream.Collectors.toList()); // 9 个被邀
        assertThrows(XzllBusinessException.class,
                () -> service.initiateGroupCall("group_1", "1001", nineInvitees, 1),
                "群视频发起人+9被邀=10人超过9人上限应拒绝");
        verify(sessionMapper, never()).insert(any());
        verify(memberMapper, never()).insert(any());
    }

    // 群视频：发起人 + 8 被邀 = 9 人 = 上限 → 通过
    @Test
    void initiateGroupCall_videoAt9_ok() {
        List<String> eightInvitees = java.util.stream.IntStream.rangeClosed(1002, 1009)
                .mapToObj(String::valueOf).collect(java.util.stream.Collectors.toList()); // 8 个被邀
        VideoCallSession s = service.initiateGroupCall("group_1", "1001", eightInvitees, 1);
        assertEquals(0, s.getStatus(), "9 人=上限，正常建立");
    }

    // 群语音：发起人 + 15 被邀 = 16 人 = 上限 → 通过（语音上限 16）
    @Test
    void initiateGroupCall_audioAt16_ok() {
        List<String> fifteenInvitees = java.util.stream.IntStream.rangeClosed(1002, 1016)
                .mapToObj(String::valueOf).collect(java.util.stream.Collectors.toList()); // 15 个被邀
        VideoCallSession s = service.initiateGroupCall("group_1", "1001", fifteenInvitees, 2);
        assertEquals(0, s.getStatus(), "语音 16 人=上限，正常建立");
    }

    // 群语音：发起人 + 16 被邀 = 17 人 > 16 上限 → 拒绝
    @Test
    void initiateGroupCall_audioOver16_rejected() {
        List<String> sixteenInvitees = java.util.stream.IntStream.rangeClosed(1002, 1017)
                .mapToObj(String::valueOf).collect(java.util.stream.Collectors.toList()); // 16 个被邀
        assertThrows(XzllBusinessException.class,
                () -> service.initiateGroupCall("group_1", "1001", sixteenInvitees, 2),
                "群语音发起人+16被邀=17人超过16人上限应拒绝");
        verify(sessionMapper, never()).insert(any());
    }

    // ===== feat-call-group：群通话成员陆续加入与状态聚合 =====

    // 首个被邀请成员接听：CAS session.status 0→1 + member 0→1（首人加入触发通话中）
    @Test
    void answerGroupCall_firstJoin_setsSessionStatus1() {
        VideoCallSession s = groupSession("gcall_1", 0);
        when(sessionMapper.selectOne(any())).thenReturn(s);

        service.answerGroupCall("gcall_1", "1002");

        assertEquals(1, s.getStatus(), "首人加入 CAS status 0→1");
        verify(sessionMapper).update(any(), any()); // CAS 首人加入迁移
    }

    // 后续成员加入：session.status CAS(eq status=0) 不命中，只更新 member 行（不重复迁移）
    @Test
    void answerGroupCall_subsequentJoin_doesNotRemigrateSession() {
        VideoCallSession s = groupSession("gcall_1", 1); // 已通话中
        when(sessionMapper.selectOne(any())).thenReturn(s);
        when(sessionMapper.update(any(), any())).thenReturn(0); // CAS eq(status,0) 不命中
        VideoCallMember member = new VideoCallMember();
        member.setStatus(0);
        when(memberMapper.selectOne(any())).thenReturn(member);

        service.answerGroupCall("gcall_1", "1003");

        assertEquals(1, s.getStatus(), "后续加入 session.status 仍=1 不重复迁移");
        assertEquals(1, member.getStatus(), "member 0→1 已加入");
        assertNotNull(member.getJoinTime());
    }

    // 被邀请成员拒绝：只 member 0→2 + reason，不动 session（群通话单成员拒绝≠结束）
    @Test
    void rejectGroupCall_singleReject_doesNotAffectSession() {
        VideoCallSession s = groupSession("gcall_1", 1);
        when(sessionMapper.selectOne(any())).thenReturn(s);
        VideoCallMember member = new VideoCallMember();
        member.setStatus(0);
        when(memberMapper.selectOne(any())).thenReturn(member);

        service.rejectGroupCall("gcall_1", "1003", 1);

        assertEquals(1, s.getStatus(), "单成员拒绝不影响 session");
        assertEquals(2, member.getStatus(), "member 0→2 已拒绝");
        assertEquals(1, member.getReason(), "个人拒绝原因存 member.reason");
    }

    // ===== feat-call-group：群通话成员离开与通话结束 =====

    // 单个成员挂断：member.status 1→3 + leave_time，session 不变（COUNT(status=1) 仍>0）
    @Test
    void endGroupCall_singleLeave_setsMemberStatus3SessionUnchanged() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setGroupId("100");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // 新逻辑：一次 FOR UPDATE selectList 返回含自己在内的在线成员（im-review P1-3 改造）
        VideoCallMember member = new VideoCallMember();
        member.setUserId("1003");
        member.setStatus(1);
        VideoCallMember other = new VideoCallMember();
        other.setUserId("1001");
        other.setStatus(1);
        when(memberMapper.selectList(any())).thenReturn(List.of(member, other)); // 含自己共 2 人在线

        service.endGroupCall("gcall_1", "1003");

        assertEquals(1, s.getStatus(), "单人离开，session 仍通话中");
        assertEquals(3, member.getStatus(), "member.status 1→3 已离开");
        assertNotNull(member.getLeaveTime());
        verify(sessionMapper, never()).update(any(), any()); // 不迁移 session
    }

    // 最后一名成员离开：member 1→3，COUNT(status=1) 归零 → CAS session.status 1→2
    @Test
    void endGroupCall_lastLeave_terminatesSession() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setGroupId("100");
        s.setStartTime(LocalDateTime.now().minusSeconds(60));
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // 新逻辑：FOR UPDATE selectList 返回在线成员（只有自己），remove 自己后归零 → 结束
        VideoCallMember member = new VideoCallMember();
        member.setUserId("1002");
        member.setStatus(1);
        // 第一次：锁定快照 [member]；后续 everJoined(status IN 1,3) 查询复用同列表
        when(memberMapper.selectList(any())).thenReturn(List.of(member));

        service.endGroupCall("gcall_1", "1002"); // 非主持人成员挂断

        assertEquals(2, s.getStatus(), "最后一人离开，session→已结束");
        assertEquals(3, member.getStatus());
        verify(sessionMapper).update(any(), any()); // CAS 1→2
    }

    // 主持人结束：直接 CAS session.status 1→2 + 批量 member status=1→3
    @Test
    void endGroupCall_hostEnd_terminatesAndBatchLeaveMembers() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setCallerId("1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        VideoCallMember m1 = new VideoCallMember();
        m1.setUserId("1002");
        m1.setStatus(1);
        VideoCallMember m2 = new VideoCallMember();
        m2.setUserId("1003");
        m2.setStatus(1);
        when(memberMapper.selectList(any())).thenReturn(List.of(m1, m2));

        service.endGroupCall("gcall_1", "1001"); // 发起人=主持人结束

        assertEquals(2, s.getStatus());
        assertEquals(3, m1.getStatus(), "在线成员批量置离开");
        assertEquals(3, m2.getStatus());
    }

    // ===== feat-call-robustness-quality 任务组6：群通话终态消息未读分级（design D7 免递增快照） =====

    // 主持人正常结束：终态 CALL_MSG(GROUP_SEND_MSG=100) 的 data 必须带 noUnreadUserIds
    // = 发起人 + 已加入/曾加入成员(status IN 1,3)，消费侧据此跳过未读递增
    @Test
    void endGroupCall_hostEnd_sendsEndMsgWithNoUnreadSnapshot() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setGroupId("100");
        s.setCallerId("1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        VideoCallMember joined = new VideoCallMember();
        joined.setUserId("1002");
        joined.setStatus(1);
        VideoCallMember left = new VideoCallMember();
        left.setUserId("1003");
        left.setStatus(3);
        when(memberMapper.selectList(any())).thenReturn(List.of(joined, left));

        service.endGroupCall("gcall_1", "1001"); // 发起人=主持人结束

        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap, atLeastOnce()).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), anyString());
        ClusterEvent endMsg = captor.getAllValues().stream()
                .filter(e -> Integer.valueOf(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG)
                        .equals(e.getClusterEventType()))
                .findFirst().orElseThrow(() -> new AssertionError("主持人结束未发群通话终态消息(GROUP_SEND_MSG)"));
        JSONObject data = JSONUtil.parseObj(endMsg.getData());
        List<String> noUnread = data.getJSONArray("noUnreadUserIds").toList(String.class);
        assertTrue(noUnread.contains("1001"), "免递增名单必须含发起人 callerId");
        assertTrue(noUnread.contains("1002"), "免递增名单必须含已加入成员(status=1)");
        assertTrue(noUnread.contains("1003"), "免递增名单必须含曾加入后离开成员(status=3)");
        // 钉住快照查询口径：status IN (1,3)，防止退化成全量 member（未接听 status=0/2 会被误免递增）
        org.mockito.ArgumentCaptor<com.baomidou.mybatisplus.core.conditions.Wrapper<VideoCallMember>> wCaptor =
                org.mockito.ArgumentCaptor.forClass(com.baomidou.mybatisplus.core.conditions.Wrapper.class);
        verify(memberMapper, atLeastOnce()).selectList(wCaptor.capture());
        boolean hasStatusIn = wCaptor.getAllValues().stream().anyMatch(w -> {
            // 只检查字符串列名的 QueryWrapper（queryMemberUserIds）；Lambda wrapper 无 lambda cache 会抛错
            if (!(w instanceof com.baomidou.mybatisplus.core.conditions.query.QueryWrapper)) {
                return false;
            }
            String seg = w.getSqlSegment();
            return seg != null && seg.contains("status") && seg.contains("IN");
        });
        assertTrue(hasStatusIn, "免递增快照查询必须按 status IN (1,3) 过滤");
    }

    // 发起人在无人接听时取消：CAS status=0→2, duration=0（与超时 status=3 区分）
    @Test
    void endGroupCall_cancelBeforeAnyJoin_setsStatus2Duration0() {
        VideoCallSession s = groupSession("gcall_1", 0);
        s.setGroupId("100");
        s.setCallerId("1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // 待接听被邀请人（173 停振铃目标）
        VideoCallMember pending = new VideoCallMember();
        pending.setUserId("1002");
        pending.setRole(2);
        pending.setStatus(0);
        when(memberMapper.selectList(any())).thenReturn(List.of(pending));

        service.endGroupCall("gcall_1", "1001");

        assertEquals(2, s.getStatus(), "发起人取消 → status=2");
        assertEquals(0, s.getDuration(), "取消 duration=0");
    }

    // im-review P1-1：发起人取消也发 173 结束信令，被邀请端停止振铃（spec「发起人在无人接听时取消」）
    @Test
    void endGroupCall_cancelBeforeAnyJoin_sends173SignalToPendingInvitees() {
        VideoCallSession s = groupSession("gcall_1", 0);
        s.setGroupId("100");
        s.setCallerId("1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        VideoCallMember pending = new VideoCallMember();
        pending.setUserId("1002");
        pending.setRole(2);
        pending.setStatus(0);
        when(memberMapper.selectList(any())).thenReturn(List.of(pending));

        service.endGroupCall("gcall_1", "1001");

        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap, atLeastOnce()).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), anyString());
        ClusterEvent sig173 = captor.getAllValues().stream()
                .filter(e -> Integer.valueOf(ImConstant.ClusterEventTypeConstant.GROUP_CALL_END).equals(e.getClusterEventType()))
                .findFirst().orElseThrow(() -> new AssertionError("取消后未发 173 结束信令（被邀端会振铃到 30s 本地超时）"));
        JSONObject data = JSONUtil.parseObj(sig173.getData());
        assertEquals("gcall_1", data.getStr("callId"));
        List<String> targets = data.getJSONArray("targetUserIds").toList(String.class);
        assertTrue(targets.contains("1002"), "173 目标含待接听被邀请人（停振铃）");
    }

    @Test
    void endGroupCall_unknownCall_throws() {
        assertThrows(XzllBusinessException.class, () -> service.endGroupCall("nope", "u"));
    }

    // ===== feat-call-group：群通话超时判定全员未接（onTimeout 按 scene 分支）=====

    // group 场景 + 无 status=1 成员 → 置 status=3（无人接听）
    @Test
    void onTimeout_groupScene_noJoined_setsStatus3() {
        VideoCallSession s = groupSession("gcall_1", 0);
        s.setGroupId("100");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // im-review P0-1：超时判定查询须排除发起人(role=1)。mock 返回的是「SQL 排除发起人后」的
        // 结果(空=无被邀请人已加入)；排除条件本身由下方 wrapper 断言钉住
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.onTimeout("gcall_1");

        assertEquals(3, s.getStatus(), "被邀请成员全未接（发起人除外）→ status=3");
        // 钉住超时判定查询排除发起人（ne role）——发起人建会即 status=1，不排除则全员未接永不超时
        org.mockito.ArgumentCaptor<com.baomidou.mybatisplus.core.conditions.Wrapper<VideoCallMember>> wCaptor =
                org.mockito.ArgumentCaptor.forClass(com.baomidou.mybatisplus.core.conditions.Wrapper.class);
        verify(memberMapper, atLeastOnce()).selectList(wCaptor.capture());
        String sql = wCaptor.getAllValues().get(0).getSqlSegment();
        assertTrue(sql.contains("role") && sql.contains("<>"),
                "超时判定查询必须是 role <> 1（排除发起人），不是 eq");
    }

    // group 场景 + 有被邀请成员加入（status=1 且 role=2）→ 不超时（保持1）
    @Test
    void onTimeout_groupScene_hasJoined_notTimeout() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setGroupId("100");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        VideoCallMember joinedInvitee = new VideoCallMember();
        joinedInvitee.setUserId("1002");
        joinedInvitee.setRole(2);
        joinedInvitee.setStatus(1);
        when(memberMapper.selectList(any())).thenReturn(List.of(joinedInvitee));

        service.onTimeout("gcall_1");

        assertEquals(1, s.getStatus(), "有被邀请成员加入不超时");
    }

    // im-review P1-1：群通话超时置 3 后发 173 结束信令，停掉被邀请端振铃
    @Test
    void onTimeout_groupScene_sends173SignalToPendingInvitees() {
        VideoCallSession s = groupSession("gcall_1", 0);
        s.setGroupId("100");
        s.setCallerId("1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // status=0 待接听被邀请人（173 目标：停振铃）
        VideoCallMember pending = new VideoCallMember();
        pending.setUserId("1002");
        pending.setRole(2);
        pending.setStatus(0);
        // 第一次 selectList(status=1 且 role≠1)=空(全员未接)；第二次 queryMemberUserIds(status=0)=pending
        when(memberMapper.selectList(any())).thenReturn(List.of(), List.of(pending));

        service.onTimeout("gcall_1");

        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap, atLeastOnce()).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), anyString());
        ClusterEvent sig173 = captor.getAllValues().stream()
                .filter(e -> Integer.valueOf(ImConstant.ClusterEventTypeConstant.GROUP_CALL_END).equals(e.getClusterEventType()))
                .findFirst().orElseThrow(() -> new AssertionError("超时后未发 173 结束信令"));
        JSONObject data = JSONUtil.parseObj(sig173.getData());
        List<String> targets = data.getJSONArray("targetUserIds").toList(String.class);
        assertTrue(targets.contains("1002"), "173 目标含待接听被邀请人（停振铃）");
    }

    // group 场景 onTimeout 不误走单聊单被叫逻辑（c2c 不查 member 表）
    @Test
    void onTimeout_groupScene_queriesMemberTable() {
        VideoCallSession s = groupSession("gcall_1", 0);
        s.setGroupId("100");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.onTimeout("gcall_1");

        // group 场景必须查 member 表判全员未接（单聊不查）；超时成功后 173 目标查询会再查一次
        verify(memberMapper, atLeast(1)).selectList(any());
    }

    // ===== 群通话信令（feat-call-group-signal）：173 经 XZLL_GROUPMSG_TOPIC 广播，data 带 targetUserIds =====
    // 171/172 首版不广播：成员进出画面由 LiveKit Participant 事件驱动（design D1 首版决策，
    // 信令用 CALL_PUSH type 下推会被客户端误当来电弹页）。用反向断言钉住「不发」。

    // 成员加入：不发任何群通话信令（171 已移除）
    @Test
    void answerGroupCall_memberJoin_noSignalSent() {
        VideoCallSession s = groupSession("gcall_1", 1); // 已通话中（首人已加入后）
        s.setGroupId("100");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        VideoCallMember self = new VideoCallMember();
        self.setUserId("1003");
        self.setStatus(0);
        when(memberMapper.selectOne(any())).thenReturn(self);

        service.answerGroupCall("gcall_1", "1003");

        verify(rocketMqProducerWrap, never()).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), any(ClusterEvent.class), anyString());
    }

    // 成员挂断（session 仍通话中）：不发任何群通话信令（172 已移除）
    @Test
    void endGroupCall_memberLeave_noSignalSent() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setGroupId("100");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // 新逻辑：FOR UPDATE selectList 返回含自己在内的在线成员
        VideoCallMember leaver = new VideoCallMember();
        leaver.setUserId("1003");
        leaver.setStatus(1);
        VideoCallMember m1 = new VideoCallMember();
        m1.setUserId("1001");
        m1.setStatus(1);
        VideoCallMember m2 = new VideoCallMember();
        m2.setUserId("1002");
        m2.setStatus(1);
        when(memberMapper.selectList(any())).thenReturn(List.of(leaver, m1, m2)); // 挂断后仍在线 2 人

        service.endGroupCall("gcall_1", "1003");

        verify(rocketMqProducerWrap, never()).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), any(ClusterEvent.class), anyString());
    }

    // 173 主持人结束：endGroupCall 主持人结束分支发 173，targetUserIds=所有曾加入成员
    @Test
    void endGroupCall_hostEnd_sends173SignalWithAllJoinedMembers() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setGroupId("100");
        s.setCallerId("1001");
        s.setStartTime(LocalDateTime.now().minusSeconds(30));
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // batchLeaveOnlineMembers 查 status=1 → 批量置 3；173 的 targetUserIds = 所有曾加入(1 或 3)
        VideoCallMember m1 = new VideoCallMember();
        m1.setUserId("1001");
        m1.setStatus(1);
        VideoCallMember m2 = new VideoCallMember();
        m2.setUserId("1002");
        m2.setStatus(1);
        VideoCallMember m3 = new VideoCallMember();
        m3.setUserId("1003");
        m3.setStatus(3); // 曾加入后离开
        // selectList 在 hostEnd 分支会先被 batchLeaveOnlineMembers 调(status=1)，再被 173 target 查询调(1或3)
        when(memberMapper.selectList(any())).thenReturn(List.of(m1, m2, m3));

        service.endGroupCall("gcall_1", "1001");

        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        // hostEnd 同时发终态 CALL 消息(GROUP_SEND_MSG=100) + 173 信令，sendClusterEvent 被调 2 次
        verify(rocketMqProducerWrap, times(2)).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), anyString());
        // 从所有事件中筛出 173
        ClusterEvent event = captor.getAllValues().stream()
                .filter(e -> Integer.valueOf(ImConstant.ClusterEventTypeConstant.GROUP_CALL_END).equals(e.getClusterEventType()))
                .findFirst().orElseThrow(() -> new AssertionError("未找到 173 事件"));
        assertEquals(ImConstant.ClusterEventTypeConstant.GROUP_CALL_END, event.getClusterEventType(),
                "主持人结束发 173 事件");
        JSONObject data = JSONUtil.parseObj(event.getData());
        assertEquals("gcall_1", data.getStr("callId"));
        assertEquals("100", data.getStr("groupId"));
        List<String> targets = data.getJSONArray("targetUserIds").toList(String.class);
        assertTrue(targets.contains("1001") && targets.contains("1002") && targets.contains("1003"),
                "173 targetUserIds 为所有曾加入成员(含已离开)，通知全员退出房间");
    }

    // ===== feat-call-group 8：群通话终态 CALL 消息 payload 带 groupId =====
    // 客户端据 payload 含 groupId 识别群通话（渲染「群通话」前缀、通话历史/未接红点补齐被邀成员记录）。

    // 主持人结束：终态消息(GROUP_SEND_MSG) msgContent 含 groupId（修复前 payload 不带 → 客户端无法识别群通话）
    @Test
    void endGroupCall_hostEnd_callMsgPayloadContainsGroupId() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setGroupId("100");
        s.setStartTime(LocalDateTime.now().minusSeconds(30));
        when(sessionMapper.selectOne(any())).thenReturn(s);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endGroupCall("gcall_1", "1001");

        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        // member 表为空 → 173 无 targetUserIds 不发，只发终态 CALL 消息(GROUP_SEND_MSG) 1 个事件
        verify(rocketMqProducerWrap, times(1)).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), anyString());
        ClusterEvent event = captor.getAllValues().stream()
                .filter(e -> Integer.valueOf(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG).equals(e.getClusterEventType()))
                .findFirst().orElseThrow(() -> new AssertionError("未找到群通话终态消息事件"));
        JSONObject ao = JSONUtil.parseObj(event.getData());
        assertEquals(com.xzll.common.constant.MsgFormatEnum.CALL_MSG.getCode(), ao.getInt("msgFormat"),
                "群通话终态消息 msgFormat=CALL_MSG(12)");
        JSONObject payload = JSONUtil.parseObj(ao.getStr("msgContent"));
        assertEquals("100", payload.getStr("groupId"), "payload 带 groupId 供客户端识别群通话场景");
        assertEquals("gcall_1", payload.getStr("callId"));
    }

    private VideoCallSession groupSession(String callId, int status) {
        VideoCallSession s = new VideoCallSession();
        s.setCallId(callId);
        s.setGroupId("group_1");
        s.setScene(2);
        s.setCallerId("1001");
        s.setRoomName("room_" + callId);
        s.setMediaType(1);
        s.setStatus(status);
        return s;
    }

    // ===== 增补：通话中追加邀请（specs「通话中追加邀请」，tasks 10.1）=====

    private VideoCallSession groupCallSession(String callId, String groupId, int status, String callerId) {
        VideoCallSession s = groupSession(callId, status);
        s.setGroupId(groupId);
        s.setCallerId(callerId);
        s.setMediaType(1);
        return s;
    }

    // 正常路径：status=1+主持人 → 插新 member(status=0) + 发 170(inviteeUserIds=新成员)
    @Test
    void inviteMore_ok_insertsMembersAndSends170() {
        VideoCallSession s = groupCallSession("gcall_1", "9001", 1, "1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        when(imUserMapper.selectOne(any())).thenReturn(userDo("1001", "张三", "https://a.png"));
        when(imGroupService.getGroupByGroupId("9001")).thenReturn(groupDto("技术交流群"));
        // 现有 member：A(1001) + B(1002) 在线
        VideoCallMember a = new VideoCallMember(); a.setUserId("1001"); a.setStatus(1);
        VideoCallMember b = new VideoCallMember(); b.setUserId("1002"); b.setStatus(1);
        // 新成员在群内（实现只查新成员群籍，不重查发起人）
        when(imGroupMemberMapper.selectGroupIdsByUserId("1003")).thenReturn(List.of("9001"));
        when(imGroupMemberMapper.selectGroupIdsByUserId("1004")).thenReturn(List.of("9001"));
        when(memberMapper.selectList(any())).thenReturn(List.of(a, b));

        service.inviteMoreToGroupCall("gcall_1", "1001", List.of("1003", "1004"));

        // 插入 2 条新 member（1003/1004，不含已在通话的 1002）
        verify(memberMapper, times(2)).insert(any(VideoCallMember.class));
        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap, atLeastOnce()).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), anyString());
        ClusterEvent ev = captor.getAllValues().stream()
                .filter(e -> Integer.valueOf(ImConstant.ClusterEventTypeConstant.GROUP_CALL_INVITE).equals(e.getClusterEventType()))
                .findFirst().orElseThrow(() -> new AssertionError("未发 170 邀请"));
        JSONObject data = JSONUtil.parseObj(ev.getData());
        List<String> invitees = data.getJSONArray("inviteeUserIds").toList(String.class);
        assertTrue(invitees.contains("1003") && invitees.contains("1004"), "170 目标为新追加成员");
    }

    // 非主持人（被邀成员）不能追加
    @Test
    void inviteMore_notHost_rejected() {
        VideoCallSession s = groupCallSession("gcall_1", "9001", 1, "1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);

        assertThrows(XzllBusinessException.class,
                () -> service.inviteMoreToGroupCall("gcall_1", "1002", List.of("1003")),
                "非发起人不能追加邀请");
        verify(memberMapper, never()).insert(any(VideoCallMember.class));
    }

    // 会话非通话中（已结束）不能追加
    @Test
    void inviteMore_notInProgress_rejected() {
        VideoCallSession s = groupCallSession("gcall_1", "9001", 2, "1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);

        assertThrows(XzllBusinessException.class,
                () -> service.inviteMoreToGroupCall("gcall_1", "1001", List.of("1003")),
                "通话已结束不能追加邀请");
        verify(memberMapper, never()).insert(any(VideoCallMember.class));
    }

    // 已在 member 表中的成员去重跳过
    @Test
    void inviteMore_existingMember_skipped() {
        VideoCallSession s = groupCallSession("gcall_1", "9001", 1, "1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        when(imUserMapper.selectOne(any())).thenReturn(userDo("1001", "张三", "https://a.png"));
        when(imGroupService.getGroupByGroupId("9001")).thenReturn(groupDto("技术交流群"));
        VideoCallMember a = new VideoCallMember(); a.setUserId("1001"); a.setStatus(1);
        VideoCallMember b = new VideoCallMember(); b.setUserId("1002"); b.setStatus(1);
        when(memberMapper.selectList(any())).thenReturn(List.of(a, b));
        // 勾了已在线的 1002 + 新人 1003（1002 去重跳过不查群籍）
        when(imGroupMemberMapper.selectGroupIdsByUserId("1003")).thenReturn(List.of("9001"));

        service.inviteMoreToGroupCall("gcall_1", "1001", List.of("1002", "1003"));

        // 只插入 1003 一条（1002 去重跳过）
        verify(memberMapper, times(1)).insert(any(VideoCallMember.class));
    }

    // 追加后超过人数上限被拒（member 总行数 8 + 新增 2 > 视频 9）
    @Test
    void inviteMore_overLimit_rejected() {
        VideoCallSession s = groupCallSession("gcall_1", "9001", 1, "1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // 现有 8 行
        List<VideoCallMember> existing = new java.util.ArrayList<>();
        for (int i = 1; i <= 8; i++) {
            VideoCallMember m = new VideoCallMember();
            m.setUserId("100" + i);
            m.setStatus(1);
            existing.add(m);
        }
        when(memberMapper.selectList(any())).thenReturn(existing);

        assertThrows(XzllBusinessException.class,
                () -> service.inviteMoreToGroupCall("gcall_1", "1001", List.of("2001", "2002")),
                "追加 2 人后超 9 人上限应拒绝");
        verify(memberMapper, never()).insert(any(VideoCallMember.class));
    }

    // ===== feat-call-robustness-quality：迟到请求终态守卫（specs「通话已终态后迟到的接听/拒接请求被幂等拒绝」）=====

    // c2c：answer 对已终态(2/3/4)会话抛明确业务异常，无副作用
    @Test
    void answerCall_terminalStatus_throwsBusinessException() {
        for (int terminal : new int[]{2, 3, 4}) {
            VideoCallSession s = session("123", terminal);
            when(sessionMapper.selectOne(any())).thenReturn(s);

            assertThrows(XzllBusinessException.class, () -> service.answerCall("123", "1002"),
                    "status=" + terminal + " 迟到 answer 应抛业务异常");
            verify(sessionMapper, never()).update(any(), any());
        }
    }

    // c2c：reject 对已终态会话抛明确业务异常，不改 member、不发消息
    @Test
    void rejectCall_terminalStatus_throwsBusinessException() {
        VideoCallSession s = session("123", 2);
        when(sessionMapper.selectOne(any())).thenReturn(s);

        assertThrows(XzllBusinessException.class, () -> service.rejectCall("123", "1002", 1),
                "迟到 reject 应抛业务异常");
        verify(memberMapper, never()).updateById(any(VideoCallMember.class));
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any(C2CSendMsgAO.class));
    }

    // 群通话：answer 对已终态会话抛明确业务异常
    @Test
    void answerGroupCall_terminalStatus_throwsBusinessException() {
        for (int terminal : new int[]{2, 3}) {
            VideoCallSession s = groupSession("gcall_1", terminal);
            when(sessionMapper.selectOne(any())).thenReturn(s);

            assertThrows(XzllBusinessException.class, () -> service.answerGroupCall("gcall_1", "1002"),
                    "status=" + terminal + " 迟到群 answer 应抛业务异常");
            verify(memberMapper, never()).updateById(any(VideoCallMember.class));
        }
        // im-review P1：守卫须锁读（FOR UPDATE）——钉住机制，防退化为快照读后 TOCTOU 窗口复现
        org.mockito.ArgumentCaptor<com.baomidou.mybatisplus.core.conditions.Wrapper<VideoCallSession>> sCaptor =
                org.mockito.ArgumentCaptor.forClass(com.baomidou.mybatisplus.core.conditions.Wrapper.class);
        verify(sessionMapper, atLeastOnce()).selectOne(sCaptor.capture());
        assertTrue(sCaptor.getAllValues().stream().anyMatch(w -> w.getSqlSegment() != null && w.getSqlSegment().contains("FOR UPDATE")),
                "守卫查询必须 FOR UPDATE 锁读");    }

    // 群通话：reject 对已终态会话抛明确业务异常
    @Test
    void rejectGroupCall_terminalStatus_throwsBusinessException() {
        VideoCallSession s = groupSession("gcall_1", 3);
        when(sessionMapper.selectOne(any())).thenReturn(s);

        assertThrows(XzllBusinessException.class, () -> service.rejectGroupCall("gcall_1", "1002", 1),
                "迟到群 reject 应抛业务异常");
        verify(memberMapper, never()).updateById(any(VideoCallMember.class));
        // im-review P1：守卫须锁读（FOR UPDATE）——钉住机制，防退化为快照读后 TOCTOU 窗口复现
        org.mockito.ArgumentCaptor<com.baomidou.mybatisplus.core.conditions.Wrapper<VideoCallSession>> sCaptor =
                org.mockito.ArgumentCaptor.forClass(com.baomidou.mybatisplus.core.conditions.Wrapper.class);
        verify(sessionMapper, atLeastOnce()).selectOne(sCaptor.capture());
        assertTrue(sCaptor.getAllValues().stream().anyMatch(w -> w.getSqlSegment() != null && w.getSqlSegment().contains("FOR UPDATE")),
                "守卫查询必须 FOR UPDATE 锁读");    }

    // ===== feat-call-robustness-quality：取消时收尾发起人 member 行（specs「发起人在无人接听时取消」AND 发起人 member 行收尾为 3）=====

    @Test
    void endGroupCall_cancel_finalizesCallerMemberRow() {
        VideoCallSession s = groupSession("gcall_1", 0);
        s.setGroupId("100"); // 信令/终态消息里 buildGroupChatId 需数字 groupId
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // 取消分支 queryMemberUserIds(callId,0) 查待接听人（173 目标）
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endGroupCall("gcall_1", "1001");

        // 发起人 member 行（role=1）被收尾为 status=3
        org.mockito.ArgumentCaptor<com.baomidou.mybatisplus.core.conditions.Wrapper<VideoCallMember>> wCaptor =
                org.mockito.ArgumentCaptor.forClass(com.baomidou.mybatisplus.core.conditions.Wrapper.class);
        verify(memberMapper, atLeastOnce()).update(org.mockito.ArgumentMatchers.<VideoCallMember>any(), wCaptor.capture());
        boolean found = wCaptor.getAllValues().stream().anyMatch(w -> {
            String seg = w.getSqlSegment() == null ? "" : w.getSqlSegment();
            String set = (w instanceof com.baomidou.mybatisplus.core.conditions.update.UpdateWrapper)
                    ? ((com.baomidou.mybatisplus.core.conditions.update.UpdateWrapper<VideoCallMember>) w).getSqlSet() : "";
            return seg.contains("role") && set != null && set.contains("status") && set.contains("leave_time");
        });
        assertTrue(found, "取消时必须把发起人 member 行（role=1）置 status=3，不留 status=1 残留");
    }

    // ===== feat-call-robustness-quality：计时口径统一（D4，specs「duration 与计时口径以 session.start_time 为准」）=====

    // c2c 通话中挂断：duration 由服务端用 end_time - session.start_time 计算，不信客户端传值
    @Test
    void endCall_status1_computesDurationFromStartTime() {
        VideoCallSession session = session("123", 1);
        session.setStartTime(LocalDateTime.now().minusSeconds(30));
        when(sessionMapper.selectOne(any())).thenReturn(session);
        when(memberMapper.selectList(any())).thenReturn(List.of());

        service.endCall("123", "1001", 999); // 客户端传 999，服务端应忽略

        assertEquals(2, session.getStatus());
        assertTrue(session.getDuration() >= 29 && session.getDuration() <= 31,
                "duration 应为服务端计算的约 30s，实际=" + session.getDuration());
    }

    // ===== feat-call-robustness-quality：事务提交后再发信令（D3，specs「先提交状态事务、后发信令」）=====

    // 事务同步激活时：信令/终态消息在 afterCommit 才发；无事务环境（单测直调）立即发
    @Test
    void endGroupCall_lastLeave_sendsSignalOnlyAfterCommit() {
        VideoCallSession s = groupSession("gcall_1", 1);
        s.setGroupId("100"); // 信令里 buildGroupChatId 需数字 groupId
        s.setStartTime(LocalDateTime.now().minusSeconds(10));
        when(sessionMapper.selectOne(any())).thenReturn(s);
        // FOR UPDATE 在线行 = 本人；后续 queryMemberUserIds(1,3) = 本人
        VideoCallMember self = new VideoCallMember();
        self.setUserId("1002");
        self.setRole(2);
        self.setStatus(1);
        when(memberMapper.selectList(any())).thenReturn(List.of(self));

        org.springframework.transaction.support.TransactionSynchronizationManager.initSynchronization();
        try {
            service.endGroupCall("gcall_1", "1002");
            verify(rocketMqProducerWrap, never()).sendClusterEvent(any(), any(), anyString());
            verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());

            // 模拟事务提交
            org.springframework.transaction.support.TransactionSynchronizationManager.getSynchronizations()
                    .forEach(org.springframework.transaction.support.TransactionSynchronization::afterCommit);
            verify(rocketMqProducerWrap, atLeastOnce()).sendClusterEvent(any(), any(), anyString());
        } finally {
            org.springframework.transaction.support.TransactionSynchronizationManager.clearSynchronization();
        }
    }

    // 增补：已离开/未接/已拒绝成员可被重新邀请（去重只对在线 status=1 生效）
    // 现象实锤：146 加入 14s 后离开，主持人再邀请被"全部已在本通话"静默跳过（runId 冒烟 2026-08-18）
    @Test
    void inviteMore_reInvitesLeftMember_resetsAndSends170() {
        VideoCallSession s = groupCallSession("gcall_1", "9001", 1, "1001");
        when(sessionMapper.selectOne(any())).thenReturn(s);
        when(imUserMapper.selectOne(any())).thenReturn(userDo("1001", "张三", "https://a.png"));
        when(imGroupService.getGroupByGroupId("9001")).thenReturn(groupDto("技术交流群"));
        // caller 在线 + 1002 已离开（status=3，重新邀请对象）
        VideoCallMember a = new VideoCallMember(); a.setUserId("1001"); a.setStatus(1);
        VideoCallMember b = new VideoCallMember(); b.setUserId("1002"); b.setStatus(3);
        when(memberMapper.selectList(any())).thenReturn(List.of(a, b));
        when(imGroupMemberMapper.selectGroupIdsByUserId("1002")).thenReturn(List.of("9001"));

        service.inviteMoreToGroupCall("gcall_1", "1001", List.of("1002"));

        // 不插新行（复用既有 member 行）
        verify(memberMapper, never()).insert(any(VideoCallMember.class));
        // 重置 1002 的 member 行为待接听（status=0）
        verify(memberMapper, atLeastOnce()).update(any(), any());
        // 170 邀请广播重发（目标含 1002）
        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap, atLeastOnce()).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), anyString());
        assertTrue(captor.getAllValues().stream().anyMatch(e ->
                        e.getClusterEventType() == ImConstant.ClusterEventTypeConstant.GROUP_CALL_INVITE),
                "重新邀请必须重发 170");
    }

}