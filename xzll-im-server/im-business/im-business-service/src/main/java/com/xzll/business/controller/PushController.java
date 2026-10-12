package com.xzll.business.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import lombok.Data;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.web.bind.annotation.*;

import jakarta.annotation.Resource;
import java.util.concurrent.TimeUnit;

/**
 * 推送设备Token注册控制器
 * 客户端初始化MobPush后，调用此接口将设备Token绑定到用户
 */
@Slf4j
@RestController
@RequestMapping("/api/push")
public class PushController extends BaseController {

    private static final String DEVICE_TOKEN_KEY_PREFIX="push:device_token:";

    @Resource
    private StringRedisTemplate stringRedisTemplate;

    /**
     * 注册设备推送Token
     */
    @PostMapping("/register")
    public WebBaseResponse<String> registerDeviceToken(@RequestBody DeviceTokenRegisterAO ao) {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录");
            }
            log.info("[Push] 注册设备Token: userId={}, platform={}, registrationId={}",
                    userId, ao.getPlatform(), ao.getRegistrationId());

            // 存储userId -> registrationId 映射（Redis Hash）
            String key = DEVICE_TOKEN_KEY_PREFIX + userId;
            stringRedisTemplate.opsForHash().put(key, "registrationId", ao.getRegistrationId());
            stringRedisTemplate.opsForHash().put(key, "platform", ao.getPlatform());
            // 30天过期，客户端需定期重新注册
            stringRedisTemplate.expire(key, 30, TimeUnit.DAYS);

            log.info("[Push] 设备Token注册成功: userId={}", userId);
            return WebBaseResponse.returnResultSuccess("注册成功");
        } catch (Exception e) {
            log.error("[Push] 设备Token注册失败", e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 注销设备推送Token（用户退出登录时调用）
     */
    @DeleteMapping("/unregister")
    public WebBaseResponse<String> unregisterDeviceToken() {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录");
            }
            log.info("[Push] 注销设备Token: userId={}", userId);

            String key = DEVICE_TOKEN_KEY_PREFIX + userId;
            Boolean deleted = stringRedisTemplate.delete(key);

            if (Boolean.TRUE.equals(deleted)) {
                log.info("[Push] 设备Token注销成功: userId={}", userId);
                return WebBaseResponse.returnResultSuccess("注销成功");
            } else {
                log.info("[Push] 设备Token不存在或已注销: userId={}", userId);
                return WebBaseResponse.returnResultSuccess("无注册信息");
            }
        } catch (Exception e) {
            log.error("[Push] 设备Token注销失败", e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    @Data
    public static class DeviceTokenRegisterAO {
        /** MobPush RegistrationId */
        private String registrationId;
        /** 平台: android / ios */
        private String platform;
    }
}
