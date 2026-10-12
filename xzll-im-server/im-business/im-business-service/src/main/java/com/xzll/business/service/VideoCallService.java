package com.xzll.business.service;

import com.xzll.business.entity.mysql.VideoCallSession;

import java.util.List;

/**
 * 音视频通话服务接口
 */
public interface VideoCallService {

    /**
     * 发起通话
     *
     * @param callerId 呼叫人ID
     * @param calleeId 被呼叫人ID
     * @param mediaType 1=视频, 2=语音
     * @return 通话会话
     */
    VideoCallSession initiateCall(String callerId, String calleeId, int mediaType);

    /**
     * 接听通话
     *
     * @param callId 通话ID
     * @param userId 接听人ID
     */
    void answerCall(String callId, String userId);

    /**
     * 拒绝通话
     *
     * @param callId 通话ID
     * @param userId 拒绝人ID
     * @param reason 拒绝原因: 1=用户拒绝, 2=忙线, 3=超时
     */
    void rejectCall(String callId, String userId, int reason);

    /**
     * 结束通话
     *
     * @param callId   通话ID
     * @param userId   结束人ID
     * @param duration 通话时长（秒）
     */
    void endCall(String callId, String userId, int duration);

    /**
     * 获取通话详情
     *
     * @param callId 通话ID
     * @return 通话会话
     */
    VideoCallSession getCallDetail(String callId);

    /**
     * 获取通话历史
     *
     * @param userId   用户ID
     * @param page     页码
     * @param pageSize 每页大小
     * @return 通话列表
     */
    List<VideoCallSession> getCallHistory(String userId, int page, int pageSize);

    /**
     * 通话超时判定（离线未接兜底，由延迟消息消费者触发）。
     * 查 video_call_session.status：=0（仍呼叫中、被叫未接）→ set 3（无人接听）+ 发"未接来电"CALL 消息；
     * ∈{1,2,3,4}（已接听/结束/超时/拒绝）→ 幂等忽略。
     *
     * @param callId 通话ID
     */
    void onTimeout(String callId);

    // ======================= 群通话（feat-call-group，scene=2）=======================

    /**
     * 发起群通话：发起人勾选群内成员邀请。
     * 校验发起人在群 + 人数上限（视频≤9/语音≤16 含发起人）+ 建 session(scene=2, calleeId 空, groupId 填)
     * + 批量写 member(发起人 role=1 已加入 + N 个被叫 role=2 待接听) + 发 60s 延迟超时消息
     * + 程序化发 170 INVITE 邀请广播（经 XZLL_GROUPMSG_TOPIC，data 带 inviteeUserIds/groupName/
     *   callerName/callerAvatar，im-connect GroupMsgBroadcastConsumer 消费后只推被邀请子集）。
     *
     * @param groupId   群组ID
     * @param callerId  发起人ID
     * @param memberIds 被邀请成员ID列表
     * @param mediaType 1=视频, 2=语音
     * @return 通话会话（含 callId/roomName）
     */
    VideoCallSession initiateGroupCall(String groupId, String callerId, List<String> memberIds, int mediaType);

    /**
     * 群通话接听加入。首人加入 CAS session.status 0→1（通话中）；后续加入只更新 member 行（CAS 不命中不重复迁移）。
     *
     * @param callId 通话ID
     * @param userId 接听人ID
     */
    void answerGroupCall(String callId, String userId);

    /**
     * 群通话成员拒绝。只更新本人 member 行 status=2 + reason，不影响 session（与单聊任一拒绝即结束不同）。
     *
     * @param callId 通话ID
     * @param userId 拒绝人ID
     * @param reason 个人拒绝原因: 1=用户拒绝, 2=忙线
     */
    void rejectGroupCall(String callId, String userId, int reason);

    /**
     * 增补：通话中追加邀请（主持人拉人，specs「通话中追加邀请」）。
     * 校验：session scene=2 且 status=1（通话中）+ 请求者是发起人 + 新成员在群内且不在现有 member 表（去重）
     * + 追加后总人数（member 表总行数）不超过媒体类型上限（视频 9/语音 16）。
     * 通过后为新成员写 member 行（role=2 status=0）并经 170 广播下发邀请信令。
     * 被追加成员接听走 answerGroupCall 的「后续成员加入」分支；不接听由客户端 30s 自动拒绝兜底，
     * 服务端不重复发起超时判定（通话本身进行中，超时只判 status=0）。
     *
     * @param callId        通话ID
     * @param callerId      请求人ID（须为该通话发起人）
     * @param newMemberIds  追加邀请的成员ID列表
     */
    void inviteMoreToGroupCall(String callId, String callerId, List<String> newMemberIds);

    /**
     * 群通话挂断。分三种语义：
     * ① 发起人 status=0 时挂断 → 取消整通（CAS status 0→2, duration=0）；
     * ② 已加入成员挂断 → member.status 1→3 + leave_time，COUNT(status=1) 归零才 CAS session.status 1→2；
     * ③ 发起人 status=1 时结束 → 主持人结束（直接 CAS session.status 1→2 + 批量 member→3）。
     * duration 由服务端用 end_time - start_time 聚合算。
     *
     * @param callId 通话ID
     * @param userId 挂断人ID
     */
    void endGroupCall(String callId, String userId);
}
