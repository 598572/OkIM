package com.xzll.business.controller;

import com.xzll.business.dto.request.ChatHistoryQueryDTO;
import com.xzll.business.dto.response.ChatHistoryResponseDTO;
import com.xzll.business.service.GroupChatHistoryService;
import com.xzll.business.service.impl.ImC2CMsgRecordMongoServiceImpl;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.ChatIdUtils;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2025/10/30
 * @Description: 聊天历史记录查询控制器 (基于MongoDB)
 */
@RestController
@RequestMapping("/api/chat")
@CrossOrigin
@Slf4j
public class ChatHistoryController extends BaseController {

    @Autowired
    private ImC2CMsgRecordMongoServiceImpl imC2CMsgRecordMongoService;

    @Autowired
    private GroupChatHistoryService groupChatHistoryService;

    @Autowired
    private com.xzll.business.service.ConversationSettingsService conversationSettingsService;

    /**
     * 查询C2C会话的历史聊天记录
     * POST /im-business/api/chat/c2c/history
     * 
     * @param queryDTO 查询条件
     * @return 聊天历史记录响应
     */
    @PostMapping("/c2c/history")
    public WebBaseResponse<ChatHistoryResponseDTO> queryChatHistory(@RequestBody ChatHistoryQueryDTO queryDTO) {
        // 从网关获取当前登录用户ID（安全）
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        
        // 设置当前用户ID到查询DTO中，覆盖客户端传递的userId（安全考虑）
        queryDTO.setUserId(currentUserId);
        
        log.info("接收聊天历史查询请求: chatId={}, userId={}, lastMsgId={}, pageSize={}, startTime={}, endTime={}, includeAnchor={}",
                queryDTO.getChatId(), queryDTO.getUserId(), queryDTO.getLastMsgId(),
                queryDTO.getPageSize(), queryDTO.getStartTime(), queryDTO.getEndTime(), queryDTO.getIncludeAnchor());

        try {
            // 参数校验
            if (queryDTO.getChatId() == null || queryDTO.getChatId().trim().isEmpty()) {
                return WebBaseResponse.returnResultError("chatId不能为空");
            }
            
            // 应用层权限前置验证：检查用户是否有权访问该会话（使用网关传递的用户ID）
            if (!isUserAuthorizedForChat(currentUserId, queryDTO.getChatId())) {
                return WebBaseResponse.returnResultError("无权访问此会话记录");
            }

            // 清空记录水位过滤：只返回 clearTime 之后的消息（走查 7 轮，仅清自己视角）
            Long clearTime = conversationSettingsService.getClearTime(currentUserId, queryDTO.getChatId());
            if (clearTime != null
                    && (queryDTO.getStartTime() == null || queryDTO.getStartTime() <= clearTime)) {
                queryDTO.setStartTime(clearTime + 1);
            }
            
            if (queryDTO.getPageSize() == null || queryDTO.getPageSize() <= 0) {
                queryDTO.setPageSize(50); // 默认50条
            }
            
            if (queryDTO.getPageSize() > 100) {
                queryDTO.setPageSize(100); // 最大100条
            }
            
            if (queryDTO.getReverse() == null) {
                queryDTO.setReverse(true); // 默认倒序
            }

            // 调用服务查询
            ChatHistoryResponseDTO response = imC2CMsgRecordMongoService.queryChatHistory(queryDTO);
            
            log.info("聊天历史查询完成: chatId={}, userId={}, 查询到{}条记录, hasMore={}", 
                    queryDTO.getChatId(), currentUserId, 
                    response.getCurrentPageSize(), response.getHasMore());
            
            return WebBaseResponse.returnResultSuccess(response);
            
        } catch (Exception e) {
            log.error("聊天历史查询失败: chatId={}, userId={}", 
                    queryDTO.getChatId(), currentUserId, e);
            return WebBaseResponse.returnResultError("查询聊天历史失败，请稍后重试");
        }
    }

    /**
     * 检查用户是否有权访问指定会话
     * 使用ChatIdUtils统一解析chatId，验证当前用户是否为参与者之一
     * 
     * @param userId 当前用户ID
     * @param chatId 会话ID (格式如: 100-1-123-456)
     * @return 是否有权访问
     */
    private boolean isUserAuthorizedForChat(String userId, String chatId) {
        if (userId == null || chatId == null) {
            return false;
        }
        
        try {
            // 使用ChatIdUtils统一解析逻辑
            boolean authorized = ChatIdUtils.isUserAuthorizedForChat(userId, chatId);
            
            if (authorized) {
                log.debug("用户 {} 有权访问会话 {}", userId, chatId);
            } else {
                // 获取参与用户列表用于日志输出
                List<String> participants = ChatIdUtils.getParticipantUserIds(chatId);
                log.warn("用户 {} 无权访问会话 {}, 参与者: {}", userId, chatId, String.join(",", participants));
            }
            
            return authorized;
            
        } catch (Exception e) {
            log.error("验证会话权限失败: userId={}, chatId={}", userId, chatId, e);
            return false;
        }
    }

    /**
     * 查询群聊历史记录
     * POST /im-business/api/chat/group/history
     *
     * @param chatId 群聊chatId (格式: 100-2-{groupId})
     * @param lastMsgId 上一页最后一条消息ID（分页游标，可选）
     * @param pageSize 每页条数，默认50
     */
    @PostMapping("/group/history")
    public WebBaseResponse<Map<String, Object>> queryGroupChatHistory(
            @RequestParam String chatId,
            @RequestParam(required = false) String lastMsgId,
            @RequestParam(defaultValue = "50") Integer pageSize,
            @RequestParam(required = false) Boolean reverse,
            @RequestParam(defaultValue = "false") Boolean includeAnchor) {
        try {
            String currentUserId = getCurrentUserIdWithValidation();
            if (currentUserId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }

            // 验证chatId是群聊格式(100-2-*)
            if (chatId == null || !chatId.startsWith("100-2-")) {
                return WebBaseResponse.returnResultError("chatId格式不正确，群聊chatId应以100-2-开头");
            }

            if (pageSize <= 0 || pageSize > 100) {
                pageSize = 50;
            }

            log.info("群聊历史查询: chatId={}, userId={}, lastMsgId={}, pageSize={}, reverse={}, includeAnchor={}",
                    chatId, currentUserId, lastMsgId, pageSize, reverse, includeAnchor);

            Map<String, Object> result = groupChatHistoryService.queryGroupHistory(
                    chatId, lastMsgId, pageSize, currentUserId, reverse,
                    Boolean.TRUE.equals(includeAnchor));
            // 检查是否有权限错误返回
            if (result.containsKey("error")) {
                return WebBaseResponse.returnResultError((String) result.get("error"));
            }
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("群聊历史查询失败: chatId={}", chatId, e);
            return WebBaseResponse.returnResultError("查询群聊历史失败，请稍后重试");
        }
    }

    /**
     * 查询某条群消息的已读/未读成员名单（feat-group-read-count，钉钉模式详情页）
     * POST /im-business/api/chat/group/readDetail
     *
     * @param chatId 群聊 chatId（100-2-groupId）
     * @param msgId  目标消息 msgId
     */
    @PostMapping("/group/readDetail")
    public WebBaseResponse<Map<String, Object>> queryGroupReadDetail(
            @RequestParam String chatId,
            @RequestParam String msgId) {
        try {
            String currentUserId = getCurrentUserIdWithValidation();
            if (currentUserId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }
            if (chatId == null || !chatId.startsWith("100-2-")) {
                return WebBaseResponse.returnResultError("chatId格式不正确，群聊chatId应以100-2-开头");
            }
            Map<String, Object> result = groupChatHistoryService.getReadDetail(chatId, msgId);
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("群消息已读详情查询失败: chatId={}, msgId={}", chatId, msgId, e);
            return WebBaseResponse.returnResultError("查询已读详情失败，请稍后重试");
        }
    }

    /**
     * 群已读增量查询（feat-group-read-count-refresh）
     * POST /im-business/api/chat/group/read-counts
     *
     * @param chatId    群聊 chatId（100-2-groupId）
     * @param fromMsgId 区间下界（含）
     * @param toMsgId   区间上界（含）
     */
    @PostMapping("/group/read-counts")
    public WebBaseResponse<Map<String, Object>> queryGroupReadCounts(
            @RequestParam String chatId,
            @RequestParam String fromMsgId,
            @RequestParam String toMsgId) {
        try {
            String currentUserId = getCurrentUserIdWithValidation();
            if (currentUserId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }
            if (chatId == null || !chatId.startsWith("100-2-")) {
                return WebBaseResponse.returnResultError("chatId格式不正确，群聊chatId应以100-2-开头");
            }
            log.info("群已读增量查询: chatId={}, fromMsgId={}, toMsgId={}, userId={}",
                    chatId, fromMsgId, toMsgId, currentUserId);
            Map<String, Object> result = groupChatHistoryService.queryGroupReadCounts(
                    chatId, fromMsgId, toMsgId, currentUserId);
            if (result.containsKey("error")) {
                return WebBaseResponse.returnResultError((String) result.get("error"));
            }
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("群已读增量查询失败: chatId={}, fromMsgId={}, toMsgId={}",
                    chatId, fromMsgId, toMsgId, e);
            return WebBaseResponse.returnResultError("查询群已读状态失败，请稍后重试");
        }
    }

}
