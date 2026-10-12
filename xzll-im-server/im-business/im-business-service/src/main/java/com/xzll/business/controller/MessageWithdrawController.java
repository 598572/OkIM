package com.xzll.business.controller;

import com.xzll.business.service.MessageWithdrawService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: C2C消息撤回REST API
 *
 * 接口：
 * POST /api/message/withdraw - 撤回C2C消息
 */
@Slf4j
@RestController
@RequestMapping("/api/message")
@CrossOrigin
public class MessageWithdrawController extends BaseController {

    @Resource
    private MessageWithdrawService messageWithdrawService;

    /**
     * 撤回C2C消息
     *
     * 请求参数:
     * - chatId: 会话ID
     * - msgId: 消息ID
     * - userId: 当前用户ID
     *
     * 逻辑：
     * 1. 从MongoDB查消息，验证发送者是当前用户
     * 2. 验证发送时间 < 2分钟
     * 3. 更新msg_status=5(撤回)
     * 4. 通过MQ广播撤回通知给对方
     * 5. 返回成功
     */
    @PostMapping("/withdraw")
    public WebBaseResponse<Boolean> withdrawMessage(@RequestBody Map<String, String> params) {
        String chatId = params.get("chatId");
        String msgId = params.get("msgId");
        // 从token获取当前用户ID，防止IDOR越权
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[C2C消息撤回API] 收到撤回请求 - chatId:{}, msgId:{}, userId:{}", chatId, msgId, userId);

        try {
            // 参数校验
            if (chatId == null || chatId.trim().isEmpty()) {
                return WebBaseResponse.returnResultError("chatId不能为空");
            }
            if (msgId == null || msgId.trim().isEmpty()) {
                return WebBaseResponse.returnResultError("msgId不能为空");
            }

            boolean result = messageWithdrawService.withdrawMessage(chatId, msgId, userId);

            if (result) {
                log.info("[C2C消息撤回API] 撤回成功 - msgId:{}", msgId);
                return WebBaseResponse.returnResultSuccess(true);
            } else {
                log.warn("[C2C消息撤回API] 撤回失败 - msgId:{}", msgId);
                return WebBaseResponse.returnResultError("撤回失败，请检查消息是否超过2分钟或您是否有权限撤回");
            }

        } catch (Exception e) {
            log.error("[C2C消息撤回API] 撤回异常 - chatId:{}, msgId:{}", chatId, msgId, e);
            return WebBaseResponse.returnResultError("撤回失败，请稍后重试");
        }
    }
}
