package com.xzll.connect.consumer;

import com.xzll.grpc.CallEndReq;
import com.xzll.grpc.CallPush;
import org.junit.jupiter.api.Test;

import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * feat-call-group-signal 消费侧：GroupMsgBroadcastConsumer 群通话信令 170/173。
 *
 * 钉三件事：
 * 1. filterLocalTargets：inviteeUserIds/targetUserIds ∩ 本机在线成员
 * 2. buildGroupCallPush：170 下推 CallPush（带 groupId/scene=2/roomName，to=当前目标）
 * 3. buildGroupCallEndPush：173 下推 CallEndReq（带 groupId/scene=2）
 *
 * 171/172 首版不广播：成员进出画面由 LiveKit Participant 事件驱动（design D1 首版决策）。
 * 不推全群：只推交集，避免给无关在线成员发通话信令。
 */
class GroupCallSignalConsumerTest {

    // ==================== filterLocalTargets ====================

    @Test
    void filterLocalTargets_inviteIntersectsLocalOnline_onlyPushIntersection() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        // 被邀请人 [1002,1003,1004]，本机在线 [1003,1004,1005] → 交集 [1003,1004]
        List<String> inviteeUserIds = Arrays.asList("1002", "1003", "1004");
        Set<String> localOnline = new HashSet<>(Arrays.asList("1003", "1004", "1005"));

        Set<String> targets = consumer.filterLocalTargets(inviteeUserIds, localOnline);

        assertEquals(2, targets.size());
        assertTrue(targets.contains("1003"));
        assertTrue(targets.contains("1004"));
        assertFalse(targets.contains("1002"), "不在本机的被邀请人不应被推送");
        assertFalse(targets.contains("1005"), "本机在线但未被邀请的成员不应被推送");
    }

    @Test
    void filterLocalTargets_emptyIntersection_returnsEmpty() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        List<String> targetUserIds = Arrays.asList("1002", "1003");
        Set<String> localOnline = new HashSet<>(Collections.singletonList("1099"));

        Set<String> targets = consumer.filterLocalTargets(targetUserIds, localOnline);

        assertTrue(targets.isEmpty());
    }

    @Test
    void filterLocalTargets_nullTargets_returnsEmpty() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        Set<String> localOnline = new HashSet<>(Collections.singletonList("1003"));
        Set<String> targets = consumer.filterLocalTargets(null, localOnline);

        assertTrue(targets.isEmpty());
    }

    @Test
    void filterLocalTargets_emptyLocalOnline_returnsEmpty() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        List<String> targetUserIds = Arrays.asList("1002", "1003");
        Set<String> targets = consumer.filterLocalTargets(targetUserIds, Collections.emptySet());

        assertTrue(targets.isEmpty());
    }

    // ==================== buildGroupCallPush (170) ====================

    @Test
    void buildGroupCallPush_invite_setsGroupFieldsAndToPerTarget() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        Map<String, Object> data = baseData("9001", "7001", "room_7001", "1001", 1);
        data.put("groupName", "技术交流群");
        data.put("inviteeCount", 3);
        data.put("callerName", "张三");
        data.put("callerAvatar", "https://avatar/a.png");

        // to=当前推送目标 1003（群通话广播时由 consumer 按推送目标逐个填充）
        CallPush push = consumer.buildGroupCallPush(data, "1003", 170);

        assertEquals(9001L, Long.parseLong(push.getGroupId()));
        assertEquals(2, push.getScene(), "群通话 scene=2");
        assertEquals("room_7001", push.getRoomName());
        assertEquals("技术交流群", push.getGroupName());
        assertEquals(3, push.getInviteeCount());
        assertEquals(1003L, push.getTo(), "to 应为当前推送目标 userId");
        assertEquals(1001L, push.getFrom(), "from 为发起人 callerId");
        assertEquals("张三", push.getFromUserName(), "来电页展示发起人昵称（P1-2）");
        assertEquals("https://avatar/a.png", push.getFromUserAvatar(), "来电页展示发起人头像（P1-2）");
    }

    // ==================== buildGroupCallEndPush (173) ====================

    @Test
    void buildGroupCallEndPush_setsGroupFieldsAndDuration() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        Map<String, Object> data = baseData("9001", "7001", "room_7001", "1001", 1);
        data.put("duration", 120);

        CallEndReq end = consumer.buildGroupCallEndPush(data, "1003");

        assertEquals(9001L, Long.parseLong(end.getGroupId()));
        assertEquals(2, end.getScene(), "群通话 scene=2");
        assertEquals(120, end.getDuration());
        assertEquals(1003L, end.getTo(), "to 为当前推送目标");
    }

    @Test
    void buildGroupCallEndPush_nullDuration_defaultsZero() {
        GroupMsgBroadcastConsumer consumer = new GroupMsgBroadcastConsumer();

        Map<String, Object> data = baseData("9001", "7001", "room_7001", "1001", 1);

        CallEndReq end = consumer.buildGroupCallEndPush(data, "1003");

        assertEquals(0, end.getDuration());
    }

    // ==================== helpers ====================

    private Map<String, Object> baseData(String groupId, String callId, String roomName,
                                         String callerId, int mediaType) {
        // 与 im-business VideoCallServiceImpl.sendGroupCallSignal 的 data 结构对齐
        // callId/callerId/userId 必须为纯数字雪花串（ProtoConverterUtil.snowflakeStringToLong 要求）
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("groupId", groupId);
        data.put("callId", callId);
        data.put("roomName", roomName);
        data.put("callerId", callerId);
        data.put("mediaType", mediaType);
        return data;
    }
}
