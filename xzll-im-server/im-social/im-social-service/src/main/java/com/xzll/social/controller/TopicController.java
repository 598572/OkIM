package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.service.TopicService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 话题管理控制器
 */
@Slf4j
@RestController
@RequestMapping("/social/topic")
@CrossOrigin
public class TopicController extends BaseController {

    @Resource
    private TopicService topicService;

    /**
     * 获取话题列表
     *
     * @param page 页码
     * @param size 每页数量
     * @return 话题列表
     */
    @GetMapping("/list")
    public WebBaseResponse<Object> getTopicList(
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取话题列表] userId={}, page={}, size={}", currentUserId, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(topicService.getHotTopics(page, size));
        } catch (Exception e) {
            log.error("[获取话题列表] 获取话题列表失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取话题列表失败：" + e.getMessage());
        }
    }

    /**
     * 获取话题详情（包含话题下的动态）
     *
     * @param id   话题ID
     * @param page 页码
     * @param size 每页数量
     * @return 话题详情及关联动态
     */
    @GetMapping("/detail/{id}")
    public WebBaseResponse<Object> getTopicDetail(
            @PathVariable Long id,
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取话题详情] userId={}, topicId={}, page={}, size={}", currentUserId, id, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(topicService.getTopicById(String.valueOf(id)));
        } catch (Exception e) {
            log.error("[获取话题详情] 获取话题详情失败, userId={}, topicId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("获取话题详情失败：" + e.getMessage());
        }
    }

    /**
     * 获取热门话题
     *
     * @param limit 返回数量
     * @return 热门话题列表
     */
    @GetMapping("/hot")
    public WebBaseResponse<Object> getHotTopics(
            @RequestParam(defaultValue = "10") Integer limit) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取热门话题] userId={}, limit={}", currentUserId, limit);

        try {
            return WebBaseResponse.returnResultSuccess(topicService.getHotTopics(1, limit));
        } catch (Exception e) {
            log.error("[获取热门话题] 获取热门话题失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取热门话题失败：" + e.getMessage());
        }
    }
}
