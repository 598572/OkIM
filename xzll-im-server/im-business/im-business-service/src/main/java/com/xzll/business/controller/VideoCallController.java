package com.xzll.business.controller;

import com.xzll.business.entity.mysql.VideoCallSession;
import com.xzll.business.service.VideoCallService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.exception.XzllBusinessException;
import com.xzll.common.pojo.base.WebBaseResponse;
import lombok.Data;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import jakarta.annotation.Resource;
import java.util.List;

/**
 * 音视频通话控制器
 */
@Slf4j
@RestController
@RequestMapping("/api/call/video")
public class VideoCallController extends BaseController {

    @Resource
    private VideoCallService videoCallService;

    /**
     * 发起通话
     */
    @PostMapping("/initiate")
    public WebBaseResponse<VideoCallSession> initiate(@RequestBody InitiateCallAO ao) {
        try {
            String userId = getCurrentUserIdWithValidation();
            log.info("[VideoCall] 发起通话: caller={}, callee={}, mediaType={}",
                    userId, ao.getCalleeId(), ao.getMediaType());
            VideoCallSession session = videoCallService.initiateCall(userId, ao.getCalleeId(), ao.getMediaType());
            return WebBaseResponse.returnResultSuccess(session);
        } catch (Exception e) {
            log.error("[VideoCall] 发起通话失败", e);
            return WebBaseResponse.returnResultError("发起通话失败，请稍后重试");
        }
    }

    /**
     * 接听通话
     */
    @PostMapping("/answer")
    public WebBaseResponse<String> answer(@RequestParam String callId) {
        try {
            String userId = getCurrentUserIdWithValidation();
            videoCallService.answerCall(callId, userId);
            return WebBaseResponse.returnResultSuccess("接听成功");
        } catch (XzllBusinessException e) {
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[VideoCall] 接听失败", e);
            return WebBaseResponse.returnResultError("接听失败，请稍后重试");
        }
    }

    // ======================= 群通话（feat-call-group）=======================

    /**
     * 发起群通话（发起人勾选群内成员邀请）
     */
    @PostMapping("/initiate-group")
    public WebBaseResponse<VideoCallSession> initiateGroup(@RequestBody InitiateGroupCallAO ao) {
        try {
            String userId = getCurrentUserIdWithValidation();
            log.info("[VideoCall][Group] 发起群通话: caller={}, groupId={}, invitees={}, mediaType={}",
                    userId, ao.getGroupId(), ao.getMemberIds(), ao.getMediaType());
            VideoCallSession session = videoCallService.initiateGroupCall(
                    ao.getGroupId(), userId, ao.getMemberIds(), ao.getMediaType());
            return WebBaseResponse.returnResultSuccess(session);
        } catch (XzllBusinessException e) {
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[VideoCall][Group] 发起群通话失败", e);
            return WebBaseResponse.returnResultError("发起群通话失败，请稍后重试");
        }
    }

    /**
     * 群通话接听加入
     */
    /**
     * 增补：通话中追加邀请（主持人拉人，specs「通话中追加邀请」）。
     */
    @PostMapping("/invite-more")
    public WebBaseResponse<String> inviteMore(@RequestBody InviteMoreAO ao) {
        try {
            String userId = getCurrentUserIdWithValidation();
            videoCallService.inviteMoreToGroupCall(ao.getCallId(), userId, ao.getMemberIds());
            return WebBaseResponse.returnResultSuccess("追加邀请已发送");
        } catch (XzllBusinessException e) {
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[VideoCall][Group] 追加邀请失败", e);
            return WebBaseResponse.returnResultError("追加邀请失败，请稍后重试");
        }
    }

    @PostMapping("/answer-group")
    public WebBaseResponse<String> answerGroup(@RequestParam String callId) {
        try {
            String userId = getCurrentUserIdWithValidation();
            videoCallService.answerGroupCall(callId, userId);
            return WebBaseResponse.returnResultSuccess("接听成功");
        } catch (XzllBusinessException e) {
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[VideoCall][Group] 接听失败", e);
            return WebBaseResponse.returnResultError("接听失败，请稍后重试");
        }
    }

    /**
     * 群通话成员拒绝
     */
    @PostMapping("/reject-group")
    public WebBaseResponse<String> rejectGroup(@RequestParam String callId,
                                               @RequestParam(defaultValue = "1") int reason) {
        try {
            String userId = getCurrentUserIdWithValidation();
            videoCallService.rejectGroupCall(callId, userId, reason);
            return WebBaseResponse.returnResultSuccess("已拒绝");
        } catch (XzllBusinessException e) {
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[VideoCall][Group] 拒绝失败", e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 群通话挂断（成员离开 / 主持人结束 / 发起人取消）
     */
    @PostMapping("/end-group")
    public WebBaseResponse<String> endGroup(@RequestParam String callId) {
        try {
            String userId = getCurrentUserIdWithValidation();
            videoCallService.endGroupCall(callId, userId);
            return WebBaseResponse.returnResultSuccess("已结束");
        } catch (XzllBusinessException e) {
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[VideoCall][Group] 结束群通话失败", e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 拒绝通话
     */
    @PostMapping("/reject")
    public WebBaseResponse<String> reject(@RequestParam String callId,
                                          @RequestParam(defaultValue = "1") int reason) {
        try {
            String userId = getCurrentUserIdWithValidation();
            videoCallService.rejectCall(callId, userId, reason);
            return WebBaseResponse.returnResultSuccess("已拒绝");
        } catch (XzllBusinessException e) {
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[VideoCall] 拒绝失败", e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 结束通话
     */
    @PostMapping("/end")
    public WebBaseResponse<String> end(@RequestParam String callId,
                                       @RequestParam(defaultValue = "0") int duration) {
        try {
            String userId = getCurrentUserIdWithValidation();
            videoCallService.endCall(callId, userId, duration);
            return WebBaseResponse.returnResultSuccess("已结束");
        } catch (XzllBusinessException e) {
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[VideoCall] 结束通话失败", e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 获取通话详情
     */
    @GetMapping("/detail/{callId}")
    public WebBaseResponse<VideoCallSession> detail(@PathVariable String callId) {
        try {
            VideoCallSession session = videoCallService.getCallDetail(callId);
            if (session == null) {
                return WebBaseResponse.returnResultError("通话不存在");
            }
            return WebBaseResponse.returnResultSuccess(session);
        } catch (Exception e) {
            log.error("[VideoCall] 获取详情失败", e);
            return WebBaseResponse.returnResultError("获取失败，请稍后重试");
        }
    }

    /**
     * 获取通话历史
     */
    @GetMapping("/history")
    public WebBaseResponse<List<VideoCallSession>> history(
            @RequestParam(defaultValue = "1") int page,
            @RequestParam(defaultValue = "20") int pageSize) {
        try {
            String userId = getCurrentUserIdWithValidation();
            List<VideoCallSession> records = videoCallService.getCallHistory(userId, page, pageSize);
            return WebBaseResponse.returnResultSuccess(records);
        } catch (Exception e) {
            log.error("[VideoCall] 获取历史失败", e);
            return WebBaseResponse.returnResultError("获取失败，请稍后重试");
        }
    }

    @Data
    public static class InitiateCallAO {
        /** 被呼叫人ID */
        private String calleeId;
        /** 媒体类型：1=视频, 2=语音 */
        private Integer mediaType;
    }

    @Data
    public static class InitiateGroupCallAO {
        /** 群组ID */
        private String groupId;
        /** 被邀请成员ID列表 */
        private List<String> memberIds;
        /** 媒体类型：1=视频, 2=语音 */
        private Integer mediaType;
    }

    /** 增补：追加邀请入参（specs「通话中追加邀请」） */
    public static class InviteMoreAO {
        private String callId;
        private java.util.List<String> memberIds;

        public String getCallId() { return callId; }
        public void setCallId(String callId) { this.callId = callId; }
        public java.util.List<String> getMemberIds() { return memberIds; }
        public void setMemberIds(java.util.List<String> memberIds) { this.memberIds = memberIds; }
    }
}
