package com.xzll.business.controller;

import com.xzll.business.entity.ConversationSettings;
import com.xzll.business.service.ConversationSettingsService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 会话设置API - 免打扰 + 置顶
 *
 * 接口：
 * PUT  /api/conversation/settings/mute  - 设置免打扰
 * PUT  /api/conversation/settings/pin   - 设置置顶
 * GET  /api/conversation/settings       - 获取所有会话设置
 */
@Slf4j
@RestController
@RequestMapping("/api/conversation/settings")
public class ConversationSettingsController extends BaseController {

    @Resource
    private ConversationSettingsService conversationSettingsService;

    /**
     * 设置免打扰
     * @param request userId, chatId, muted
     */
    @PutMapping("/mute")
    public WebBaseResponse<ConversationSettings> updateMute(@RequestBody Map<String, Object> request) {
        try {
            // 从token获取当前用户ID，防止IDOR越权
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }
            String chatId = (String) request.get("chatId");
            Boolean muted = (Boolean) request.get("muted");

            if (chatId == null || muted == null) {
                return WebBaseResponse.returnResultError("参数不完整");
            }

            ConversationSettings settings = conversationSettingsService.updateMute(userId, chatId, muted);
            log.info("会话免打扰设置成功: userId={}, chatId={}, muted={}", userId, chatId, muted);
            return WebBaseResponse.returnResultSuccess(settings);
        } catch (Exception e) {
            log.error("设置免打扰失败: {}", e.getMessage(), e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 设置置顶
     * @param request userId, chatId, pinned
     */
    @PutMapping("/pin")
    public WebBaseResponse<ConversationSettings> updatePin(@RequestBody Map<String, Object> request) {
        try {
            // 从token获取当前用户ID，防止IDOR越权
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }
            String chatId = (String) request.get("chatId");
            Boolean pinned = (Boolean) request.get("pinned");

            if (chatId == null || pinned == null) {
                return WebBaseResponse.returnResultError("参数不完整");
            }

            ConversationSettings settings = conversationSettingsService.updatePin(userId, chatId, pinned);
            log.info("会话置顶设置成功: userId={}, chatId={}, pinned={}", userId, chatId, pinned);
            return WebBaseResponse.returnResultSuccess(settings);
        } catch (Exception e) {
            log.error("设置置顶失败: {}", e.getMessage(), e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 清空聊天记录（走查 7 轮，仅清自己视角：记录用户级水位，历史查询过滤旧消息）
     * @param request chatId
     */
    @PutMapping("/clear")
    public WebBaseResponse<ConversationSettings> clearHistory(@RequestBody Map<String, Object> request) {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }
            String chatId = (String) request.get("chatId");
            if (chatId == null || chatId.trim().isEmpty()) {
                return WebBaseResponse.returnResultError("参数不完整");
            }
            ConversationSettings settings = conversationSettingsService.clearHistory(userId, chatId.trim());
            log.info("清空聊天记录成功: userId={}, chatId={}", userId, chatId);
            return WebBaseResponse.returnResultSuccess(settings);
        } catch (Exception e) {
            log.error("清空聊天记录失败: {}", e.getMessage(), e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 获取当前用户所有会话设置
     */
    @GetMapping
    public WebBaseResponse<List<ConversationSettings>> getSettings() {
        try {
            // 从token获取当前用户ID，防止IDOR越权
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }
            List<ConversationSettings> settings = conversationSettingsService.getSettings(userId);
            return WebBaseResponse.returnResultSuccess(settings);
        } catch (Exception e) {
            log.error("获取会话设置失败: {}", e.getMessage(), e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }
}
