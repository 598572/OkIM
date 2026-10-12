package com.xzll.business.controller;

import com.xzll.business.dto.request.MergeForwardRequest;
import com.xzll.business.service.GroupForwardService;
import com.xzll.business.service.MergeForwardService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.ChatIdUtils;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

/**
 * 合并转发 API
 */
@Slf4j
@RestController
@RequestMapping("/api/message/merge-forward")
public class MergeForwardController extends BaseController {

    @Resource
    private MergeForwardService mergeForwardService;

    @Resource
    private GroupForwardService groupForwardService;

    @PostMapping
    public WebBaseResponse<String> mergeForward(@RequestBody MergeForwardRequest request) {
        // 从token获取当前用户ID，防止IDOR越权（提到 try 外便于 catch 中打日志）
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        request.setUserId(userId);

        try {
            if (request.getSourceChatId() == null || request.getTargetChatId() == null) {
                return WebBaseResponse.returnResultError("参数不完整");
            }
            if (request.getMsgIds() == null || request.getMsgIds().isEmpty()) {
                return WebBaseResponse.returnResultError("请选择要转发的消息");
            }
            // 用两参重载把 mergeMsgId 放进 data（参考 MessageForwardController / GroupController）：
            // 切勿用单参 String 重载，否则会命中 returnResultSuccess(String msg) 把 msgId 错放到 msg。
            // 目标为群聊时走 GroupForwardService（GROUP_SEND_MSG MQ 通路），否则 C2C 链路
            String mergeMsgId = ChatIdUtils.isGroupChat(request.getTargetChatId())
                    ? groupForwardService.mergeForwardToGroup(request)
                    : mergeForwardService.mergeForward(request);
            return WebBaseResponse.returnResultSuccess("响应成功", mergeMsgId);
        } catch (IllegalArgumentException e) {
            // 参数/业务校验失败：返回具体原因，便于客户端区分（越权 / 源消息不存在 等）
            log.warn("[合并转发API] 业务校验失败 - userId={}, reason={}", userId, e.getMessage());
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[合并转发API] 合并转发异常 - userId={}", userId, e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }
}
