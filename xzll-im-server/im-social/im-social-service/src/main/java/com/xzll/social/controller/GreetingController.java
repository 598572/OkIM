package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.HandleGreetingAO;
import com.xzll.social.dto.SendGreetingAO;
import com.xzll.social.entity.mysql.SocialGreeting;
import com.xzll.social.service.GreetingService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 打招呼管理控制器
 */
@Slf4j
@RestController
@RequestMapping("/social/greeting")
@CrossOrigin
public class GreetingController extends BaseController {

    @Resource
    private GreetingService greetingService;

    /**
     * 发送打招呼
     *
     * @param sendGreetingAO 打招呼请求参数
     * @return 打招呼记录ID
     */
    @PostMapping("/send")
    public WebBaseResponse<Long> sendGreeting(@RequestBody SendGreetingAO sendGreetingAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[发送打招呼] userId={}, toUserId={}", currentUserId, sendGreetingAO.getToUserId());

        try {
            SocialGreeting greeting = new SocialGreeting();
            greeting.setFromUserId(Long.valueOf(currentUserId));
            greeting.setToUserId(sendGreetingAO.getToUserId());
            greeting.setContent(sendGreetingAO.getContent());
            boolean result = greetingService.sendGreeting(greeting);
            return result ? WebBaseResponse.returnResultSuccess(greeting.getId()) : WebBaseResponse.returnResultError("发送打招呼失败");
        } catch (Exception e) {
            log.error("[发送打招呼] 发送打招呼失败, userId={}, toUserId={}", currentUserId, sendGreetingAO.getToUserId(), e);
            return WebBaseResponse.returnResultError("发送打招呼失败：" + e.getMessage());
        }
    }

    /**
     * 获取收到的打招呼列表
     *
     * @param page 页码
     * @param size 每页数量
     * @return 打招呼列表
     */
    @GetMapping("/received")
    public WebBaseResponse<Object> getReceivedGreetings(
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取收到的打招呼] userId={}, page={}, size={}", currentUserId, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(greetingService.getReceivedGreetings(currentUserId, page, size));
        } catch (Exception e) {
            log.error("[获取收到的打招呼] 获取打招呼列表失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取打招呼列表失败：" + e.getMessage());
        }
    }

    /**
     * 处理打招呼（接受/忽略）
     *
     * @param id              打招呼记录ID
     * @param handleGreetingAO 处理请求参数
     * @return 操作结果
     */
    @PostMapping("/handle/{id}")
    public WebBaseResponse<Boolean> handleGreeting(
            @PathVariable Long id,
            @RequestBody HandleGreetingAO handleGreetingAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[处理打招呼] userId={}, greetingId={}, action={}", currentUserId, id, handleGreetingAO.getAction());

        try {
            boolean result;
            if (handleGreetingAO.getAction() == 0) {
                result = greetingService.acceptGreeting(String.valueOf(id), currentUserId);
            } else {
                result = greetingService.ignoreGreeting(String.valueOf(id), currentUserId);
            }
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("[处理打招呼] 处理打招呼失败, userId={}, greetingId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("处理打招呼失败：" + e.getMessage());
        }
    }
}
