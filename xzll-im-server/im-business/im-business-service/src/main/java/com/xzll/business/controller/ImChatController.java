package com.xzll.business.controller;

import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImChatService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.request.LastChatListAO;
import com.xzll.common.pojo.response.LastChatListVO;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;

import jakarta.annotation.Resource;
import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2024/12/20
 * @Description: 会话管理控制器
 */
@RestController
@RequestMapping("/api/chat")
@CrossOrigin
@Slf4j
public class ImChatController extends BaseController {

    @Resource
    private ImChatService imChatService;

    @Resource
    private ChatListService chatListService;

    /**
     * 查询最近会话列表
     * 此接口在用户登录后调用，获取初始会话列表
     * 后续会话列表更新完全依靠消息推送
     */
    @PostMapping("/lastChatList")
    public WebBaseResponse<List<LastChatListVO>> findLastChatList(@RequestBody LastChatListAO ao) {
        log.info("查询最近会话列表_入参:{}", ao);
        
        try {
            // 参数校验
            if (ao == null || ao.getUserId() == null) {
                return WebBaseResponse.returnResultError("用户ID不能为空");
            }
            
            if (ao.getCurrentPage() == null || ao.getCurrentPage() <= 0) {
                ao.setCurrentPage(1);
            }
            
            if (ao.getPageSize() == null || ao.getPageSize() <= 0) {
                ao.setPageSize(20);
            }
            
            // 限制每页最大数量
            if (ao.getPageSize() > 100) {
                ao.setPageSize(100);
            }
            
            List<LastChatListVO> result = imChatService.findLastChatList(ao);
            
            log.info("查询最近会话列表成功，用户ID:{}, 返回{}条记录", ao.getUserId(), result.size());
            return WebBaseResponse.returnResultSuccess(result);
            
        } catch (Exception e) {
            log.error("查询最近会话列表失败，用户ID:{}", ao != null ? ao.getUserId() : "null", e);
            return WebBaseResponse.returnResultError("查询会话列表失败，请稍后重试");
        }
    }

    /**
     * 清零指定会话的未读数（客户端进入聊天页时调用）
     * POST /api/chat/clearUnread
     * Body: { "userId": "xxx", "chatId": "xxx" }
     */
    @PostMapping("/clearUnread")
    public WebBaseResponse<String> clearUnread(@RequestBody Map<String, String> request) {
        String userId = request.get("userId");
        String chatId = request.get("chatId");

        if (userId == null || userId.isEmpty() || chatId == null || chatId.isEmpty()) {
            return WebBaseResponse.returnResultError("userId和chatId不能为空");
        }

        try {
            chatListService.clearUnreadCount(userId, chatId);
            log.info("清零未读数成功 - userId:{}, chatId:{}", userId, chatId);
            return WebBaseResponse.returnResultSuccess("success");
        } catch (Exception e) {
            log.error("清零未读数失败 - userId:{}, chatId:{}", userId, chatId, e);
            return WebBaseResponse.returnResultError("清零未读数失败");
        }
    }

    /**
     * 删除指定会话（服务端持久化）
     * POST /api/chat/delete
     * Body: { "chatId": "xxx" }
     *
     * 持久化效果：清空 Redis chat:list:{userId} 下该 chatId 的元数据/未读数/清零时间戳，
     * 重进会话列表时该会话不再自动出现（后续新消息到达会按既有链路重新建立）。
     * userId 从 token 解析（getCurrentUserIdWithValidation），防止 IDOR 越权删除他人会话。
     */
    @PostMapping("/delete")
    public WebBaseResponse<String> deleteConversation(@RequestBody Map<String, String> request) {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }
            String chatId = request.get("chatId");
            if (chatId == null || chatId.isEmpty()) {
                return WebBaseResponse.returnResultError("chatId不能为空");
            }

            chatListService.deleteChatMetadata(userId, chatId);
            log.info("删除会话成功 - userId:{}, chatId:{}", userId, chatId);
            return WebBaseResponse.returnResultSuccess("success");
        } catch (Exception e) {
            log.error("删除会话失败 - chatId:{}", request.get("chatId"), e);
            return WebBaseResponse.returnResultError("删除会话失败");
        }
    }
} 
