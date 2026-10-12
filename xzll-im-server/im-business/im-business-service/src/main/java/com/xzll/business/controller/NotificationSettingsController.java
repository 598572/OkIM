package com.xzll.business.controller;

import com.xzll.business.dto.request.NotificationSettingsAO;
import com.xzll.business.service.NotificationSettingsService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import jakarta.annotation.Resource;
import jakarta.validation.Valid;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 通知设置 REST API
 * 提供用户自定义推送通知偏好的接口
 */
@Slf4j
@RestController
@RequestMapping("/api/notification")
public class NotificationSettingsController extends BaseController {

    @Resource
    private NotificationSettingsService notificationSettingsService;

    /**
     * 获取当前用户的通知设置
     *
     * GET /api/notification/settings
     *
     * @return 通知设置
     */
    @GetMapping("/settings")
    public WebBaseResponse<NotificationSettingsAO> getSettings() {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录");
            }

            NotificationSettingsAO settings = notificationSettingsService.getSettings(userId);
            return WebBaseResponse.returnResultSuccess(settings);

        } catch (Exception e) {
            log.error("[NotificationSettings] 获取通知设置失败", e);
            return WebBaseResponse.returnResultError("获取通知设置失败，请稍后重试");
        }
    }

    /**
     * 更新当前用户的通知设置
     *
     * PUT /api/notification/settings
     *
     * @param settings 通知设置
     * @return 操作结果
     */
    @PutMapping("/settings")
    public WebBaseResponse<String> updateSettings(@Valid @RequestBody NotificationSettingsAO settings) {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录");
            }

            // 参数校验
            if (settings == null) {
                return WebBaseResponse.returnResultError("设置参数不能为空");
            }

            log.info("[NotificationSettings] 更新通知设置: userId={}, pushEnabled={}, groupPush={}, c2cPush={}, quietStart={}, quietEnd={}, showPreview={}",
                userId, settings.getPushEnabled(), settings.getGroupPushEnabled(),
                settings.getC2cPushEnabled(), settings.getQuietHoursStart(),
                settings.getQuietHoursEnd(), settings.getShowPreview());

            boolean success = notificationSettingsService.updateSettings(userId, settings);
            if (success) {
                return WebBaseResponse.returnResultSuccess("更新成功");
            } else {
                return WebBaseResponse.returnResultError("更新失败");
            }

        } catch (Exception e) {
            log.error("[NotificationSettings] 更新通知设置失败", e);
            return WebBaseResponse.returnResultError("更新通知设置失败，请稍后重试");
        }
    }
}
