package com.xzll.business.controller;

import com.xzll.business.dto.request.MessageForwardRequest;
import com.xzll.business.service.GroupForwardService;
import com.xzll.business.service.MessageForwardService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

/**
 * 逐条转发 API
 *
 * 接口：
 * POST /api/message/forward - 逐条转发一条消息到目标会话
 *
 * 客户端契约（xzll-im-flutter-client/lib/api/user_api.dart forwardMessage）：
 * body = { msgId, targetChatId, chatType }，不传 sourceChatId（服务端按 msgId 反查）。
 * 当前仅支持 chatType=1（单聊）。
 *
 * userId 从网关注入的 X-User-Id 请求头取（参考 UserContextUtils / BaseController.getCurrentUserIdWithValidation）。
 */
@Slf4j
@RestController
@RequestMapping("/api/message")
public class MessageForwardController extends BaseController {

    @Resource
    private MessageForwardService messageForwardService;

    @Resource
    private GroupForwardService groupForwardService;

    @PostMapping("/forward")
    public WebBaseResponse<String> forward(@RequestBody MessageForwardRequest request) {
        // 从token/getCurrentUserIdWithValidation 取当前用户ID（网关已解析到 X-User-Id 头）
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        try {
            String newMsgId;
            if (request.getChatType() != null && request.getChatType() == 2) {
                // 群聊目标：走 GroupForwardService（GROUP_SEND_MSG MQ 通路）
                newMsgId = groupForwardService.forwardToGroup(
                        String.valueOf(request.getMsgId()), request.getTargetChatId(), userId);
            } else {
                newMsgId = messageForwardService.forwardMessage(
                        String.valueOf(request.getMsgId()),
                        request.getTargetChatId(),
                        request.getChatType(),
                        userId);
            }
            // 用两参重载把 newMsgId 放进 data（参考 GroupController.createGroup）；
            // 切勿用单参 String 重载，否则会命中 returnResultSuccess(String msg) 把 msgId 错放到 msg。
            return WebBaseResponse.returnResultSuccess("响应成功", newMsgId);
        } catch (IllegalArgumentException e) {
            // 参数/业务校验失败：返回具体原因，便于客户端区分
            log.warn("[逐条转发API] 业务校验失败 - msgId={}, targetChatId={}, userId={}, reason={}",
                    request.getMsgId(), request.getTargetChatId(), userId, e.getMessage());
            return WebBaseResponse.returnResultError(e.getMessage());
        } catch (Exception e) {
            log.error("[逐条转发API] 转发异常 - msgId={}, targetChatId={}, userId={}",
                    request.getMsgId(), request.getTargetChatId(), userId, e);
            return WebBaseResponse.returnResultError("转发失败，请稍后重试");
        }
    }
}
