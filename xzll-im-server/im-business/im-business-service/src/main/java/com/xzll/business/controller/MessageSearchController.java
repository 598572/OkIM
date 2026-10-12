package com.xzll.business.controller;

import com.xzll.business.service.MessageSearchService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.web.bind.annotation.*;

import java.util.Map;

/**
 * @Author: xzll
 * @Date: 2026/04/14
 * @Description: 消息搜索控制器
 * 
 * 接口说明：
 * - GET /api/message/search: 全局搜索消息（搜索当前用户参与的所有会话）
 * - GET /api/message/search/in-chat: 在指定会话中搜索消息
 */
@RestController
@RequestMapping("/api/message")
@CrossOrigin
@Slf4j
public class MessageSearchController extends BaseController {

    @Autowired
    private MessageSearchService messageSearchService;

    /**
     * 全局搜索消息
     * GET /im-business/api/message/search?keyword=xxx&page=1&size=20
     *
     * @param keyword 搜索关键词
     * @param page 页码（从1开始），默认1
     * @param size 每页数量，默认20
     * @return 搜索结果，包含total、messages、groupByChatId
     */
    @GetMapping("/search")
    public WebBaseResponse<Map<String, Object>> searchMessages(
            @RequestParam(value = "keyword", required = false) String keyword,
            @RequestParam(value = "page", defaultValue = "1") int page,
            @RequestParam(value = "size", defaultValue = "20") int size) {

        // 获取当前用户ID
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        // 参数校验
        if (StringUtils.isBlank(keyword)) {
            return WebBaseResponse.returnResultError("搜索关键词不能为空");
        }

        if (keyword.trim().length() > 100) {
            return WebBaseResponse.returnResultError("搜索关键词过长，最多100个字符");
        }

        if (page < 1) page = 1;
        if (size < 1) size = 20;
        if (size > 50) size = 50; // 限制每页最大数量

        log.info("收到消息搜索请求: userId={}, keyword={}, page={}, size={}", currentUserId, keyword, page, size);

        try {
            Map<String, Object> result = messageSearchService.searchMessages(currentUserId, keyword, page, size);
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("消息搜索异常: userId={}, keyword={}", currentUserId, keyword, e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 在指定会话中搜索消息
     * GET /im-business/api/message/search/in-chat?chatId=xxx&keyword=xxx&page=1&size=20
     *
     * @param chatId 会话ID
     * @param keyword 搜索关键词
     * @param page 页码
     * @param size 每页数量
     * @return 搜索结果
     */
    @GetMapping("/search/in-chat")
    public WebBaseResponse<Map<String, Object>> searchMessagesInChat(
            @RequestParam(value = "chatId", required = false) String chatId,
            @RequestParam(value = "keyword", required = false) String keyword,
            @RequestParam(value = "page", defaultValue = "1") int page,
            @RequestParam(value = "size", defaultValue = "20") int size) {

        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        if (StringUtils.isBlank(chatId)) {
            return WebBaseResponse.returnResultError("chatId不能为空");
        }

        if (StringUtils.isBlank(keyword)) {
            return WebBaseResponse.returnResultError("搜索关键词不能为空");
        }

        if (page < 1) page = 1;
        if (size < 1) size = 20;
        if (size > 50) size = 50;

        try {
            Map<String, Object> result = messageSearchService.searchMessagesInChat(currentUserId, chatId, keyword, page, size);
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("会话内消息搜索异常: userId={}, chatId={}, keyword={}", currentUserId, chatId, keyword, e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }
}
