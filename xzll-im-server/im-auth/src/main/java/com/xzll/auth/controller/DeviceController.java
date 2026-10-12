package com.xzll.auth.controller;

import com.xzll.auth.config.Oauth2Config;
import com.xzll.auth.domain.DeviceInfo;
import com.xzll.auth.domain.DeviceOfflineRequest;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.enums.ImTerminalType;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.event.KickEvent;
import com.xzll.auth.service.TokenStoreHelper;
import com.xzll.common.utils.RedissonUtils;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RedissonClient;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.web.bind.annotation.*;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/**
 * @Author: hzz
 * @Date: 2026/8/24
 * @Description: 设备管理相关接口（ch7 我的设备）
 * <p>
 * 鉴权模型与 /oauth/logout 一致：网关校验 JWT + Redis token 后注入 X-User-Id 头，
 * 本服务内通过 UserContextUtils.getCurrentUserId() 取当前登录用户（忽略客户端可传的 userId），
 * 防止跨用户踢线（IDOR）。
 * <p>
 * Redis token key 结构：USER_TOKEN_KEY + userId + ":" + deviceTypeCode + ":" + MD5(token)
 */
@RestController
@Slf4j
@RequestMapping("/api/device")
public class DeviceController extends BaseController {

    @Autowired
    private RedissonUtils redissonUtils;

    @Autowired
    private RedissonClient redissonClient;

    @Autowired
    private TokenStoreHelper tokenStoreHelper;

    @Autowired
    private Oauth2Config oauth2Config;

    /**
     * 设备列表接口（ch7 设备管理）
     * <p>
     * 逻辑：
     * 1. 从当前 token（网关 X-User-Id 头）解析 userId
     * 2. 扫该 userId 下所有 USER_TOKEN_KEY + userId + ":*" 的 Redis key
     * 3. 逐个解析 deviceTypeCode，按端聚合（每端一条）
     * 4. online 恒为 true（key 存在即在线，当前设备的 key 必然在列表内）；
     *    lastActiveTime 用 token key 的创建时间推算（剩余TTL反推），拿不到则返回当前时间
     *
     * @return 设备列表（code=1 成功）
     */
    @GetMapping("/list")
    public WebBaseResponse<List<DeviceInfo>> listDevices() {
        try {
            // 第一步：用户ID以网关 X-User-Id 头（JWT 解析）为准，防 IDOR
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                log.error("设备列表获取失败：用户未登录或token无效");
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }

            // 第二步：按用户 token 索引取该用户所有设备的 token key（ch08压力：免全键空间扫描），按端聚合
            java.util.List<String> keys = tokenStoreHelper.listTokenKeys(userId, null);

            Map<Integer, DeviceInfo> deviceMap = new LinkedHashMap<>();
            if (keys != null) {
                for (String key : keys) {
                    Integer deviceTypeCode = parseDeviceTypeCodeFromKey(key);
                    if (deviceTypeCode == null) {
                        log.warn("设备列表忽略无法解析设备类型的token key: {}", key);
                        continue;
                    }
                    if (deviceMap.containsKey(deviceTypeCode)) {
                        continue; // 同端多个 token key 时按端聚合为一条（登录/刷新前会清理旧 key，正常每端一条）
                    }
                    DeviceInfo deviceInfo = new DeviceInfo();
                    deviceInfo.setDeviceTypeCode(deviceTypeCode);
                    deviceInfo.setDeviceType(getDeviceTypeLabel(deviceTypeCode));
                    deviceInfo.setOsLabel(getDeviceTypeLabel(deviceTypeCode));
                    deviceInfo.setOnline(true); // key 存在即在线
                    deviceInfo.setLastActiveTime(formatTime(estimateLastActiveTime(key)));
                    deviceMap.put(deviceTypeCode, deviceInfo);
                }
            }

            log.info("设备列表获取成功，用户ID: {}, 在线设备数: {}", userId, deviceMap.size());
            return WebBaseResponse.returnResultSuccess(new ArrayList<>(deviceMap.values()));

        } catch (Exception e) {
            log.error("设备列表获取异常", e);
            return WebBaseResponse.returnResultError("设备列表获取失败：" + e.getMessage());
        }
    }

    /**
     * 单设备下线接口（ch7 设备管理）
     * <p>
     * 逻辑：
     * 1. 从当前 token（网关 X-User-Id 头）解析 userId（忽略客户端可传 userId，防跨用户踢）
     * 2. 删除该 userId 下指定 deviceTypeCode 的全部 Redis token key（只删这一端，不删其他端）
     * 3. 发布踢线事件，通知 im-connect 关闭该端连接（与 logout 联动长连接一致）
     *
     * @param request 下线请求（deviceTypeCode 必传）
     * @return 下线结果（code=1 成功）
     */
    @PostMapping("/offline")
    public WebBaseResponse<String> offlineDevice(@RequestBody DeviceOfflineRequest request) {
        try {
            // 第一步：用户ID以网关 X-User-Id 头（JWT 解析）为准，防 IDOR 越权踢他人设备
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                log.error("单设备下线失败：用户未登录或token无效");
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }

            // 第二步：验证设备类型参数
            if (request == null || request.getDeviceTypeCode() == null) {
                log.error("单设备下线失败：设备类型参数未传");
                return WebBaseResponse.returnResultError("设备类型参数不能为空");
            }

            // 第三步：验证设备类型是否在支持范围内
            ImTerminalType deviceType = ImTerminalType.fromCode(request.getDeviceTypeCode());
            if (!isValidDeviceType(deviceType)) {
                log.error("不支持的设备类型: {}", request.getDeviceTypeCode());
                return WebBaseResponse.returnResultError(getDeviceTypeErrorMessage(deviceType));
            }

            // 第四步：删除该用户指定设备类型的所有token（pattern 只含该端 code，天然不删其他端）
            int deletedCount = deleteUserDeviceTokensForLogout(userId, deviceType);

            // 第五步：发布踢线事件，通知 im-connect 关闭该端连接（仅该端，deviceType 指定）
            publishKickEvent(userId, deviceType.getCode(), "device_offline");

            if (deletedCount > 0) {
                log.info("单设备下线成功，用户ID: {}, 设备类型: {}, 删除token数量: {}",
                        userId, deviceType.getDescription(), deletedCount);
                return WebBaseResponse.returnResultSuccess("下线成功，共下线" + deletedCount + "个token");
            } else {
                log.info("单设备下线完成，用户ID: {}, 设备类型: {}, 该设备类型无有效token",
                        userId, deviceType.getDescription());
                return WebBaseResponse.returnResultSuccess("该设备无有效token");
            }

        } catch (Exception e) {
            log.error("单设备下线异常", e);
            return WebBaseResponse.returnResultError("下线失败：" + e.getMessage());
        }
    }

    /**
     * 从 Redis token key 中解析设备类型code
     * <p>
     * key 结构：USER_TOKEN_KEY + userId + ":" + deviceTypeCode + ":" + tokenMd5
     * 从后往前取倒数第二段（userId 理论不含冒号，但倒序解析更稳）
     */
    private Integer parseDeviceTypeCodeFromKey(String key) {
        try {
            String[] parts = key.split(":");
            if (parts.length < 4) {
                return null;
            }
            return Integer.valueOf(parts[parts.length - 2]);
        } catch (Exception e) {
            log.warn("解析token key的设备类型失败: {}", key);
            return null;
        }
    }

    /**
     * 推算 token key 的创建时间（即该端最近一次登录/刷新时间）
     * <p>
     * 保存 token 时统一设置 oauth2Config.getTokenTimeOut() 秒过期，
     * 创建时间 = 当前时间 - (配置过期时长 - 剩余过期时间)；TTL 拿不到时返回当前时间。
     */
    private long estimateLastActiveTime(String key) {
        try {
            long ttlMs = redissonUtils.getExpire(key, TimeUnit.MILLISECONDS);
            long fullTtlMs = oauth2Config.getTokenTimeOut() * 1000L;
            if (ttlMs > 0 && fullTtlMs > ttlMs) {
                return System.currentTimeMillis() - (fullTtlMs - ttlMs);
            }
        } catch (Exception e) {
            log.warn("获取token剩余过期时间失败，key: {}", key, e);
        }
        return System.currentTimeMillis();
    }

    /**
     * 设备类型code转友好文案（1-Android 2-iOS 3-小程序 4-Web，以 ImTerminalType 为准）
     */
    static String getDeviceTypeLabel(int deviceTypeCode) {
        switch (deviceTypeCode) {
            case 1:
                return "Android";
            case 2:
                return "iOS";
            case 3:
                return "小程序";
            case 4:
                return "Web";
            default:
                return "未知设备";
        }
    }

    /**
     * 时间戳格式化为 yyyy-MM-dd HH:mm:ss
     */
    private String formatTime(long timeMillis) {
        return new SimpleDateFormat("yyyy-MM-dd HH:mm:ss").format(new Date(timeMillis));
    }

    /**
     * 验证设备类型是否在支持范围内
     */
    private boolean isValidDeviceType(ImTerminalType deviceType) {
        return deviceType != null && (deviceType == ImTerminalType.ANDROID || deviceType == ImTerminalType.IOS ||
                deviceType == ImTerminalType.MINI_PROGRAM || deviceType == ImTerminalType.WEB);
    }

    /**
     * 获取设备类型支持的说明信息
     */
    private String getDeviceTypeErrorMessage(ImTerminalType deviceType) {
        return "不支持的设备类型，支持的设备类型：1-Android, 2-iOS, 3-小程序, 4-Web";
    }

    /**
     * 删除用户指定端的所有token并返回删除数量（用于单设备下线）
     */
    private int deleteUserDeviceTokensForLogout(String userId, ImTerminalType deviceType) {
        try {
            List<String> keyList = tokenStoreHelper.listTokenKeys(userId, deviceType.getCode());

            if (keyList != null) {
                if (!keyList.isEmpty()) {
                    redissonUtils.deleteKeys(keyList.toArray(new String[0]));
                    tokenStoreHelper.forgetTokenKeys(userId, keyList);
                    log.debug("下线删除用户{}端{}的token，共删除{}个key", userId, deviceType.getDescription(), keyList.size());
                    return keyList.size();
                }
            }
            return 0;
        } catch (Exception e) {
            log.warn("下线删除用户{}端{}的token失败", userId, deviceType.getDescription(), e);
            return 0;
        }
    }

    /**
     * 发布踢线事件（Redis pub/sub，与 AuthController.publishKickEvent 等价实现）
     * 尽力而为：发布失败只记日志，不阻断下线主流程（token 已删除）
     *
     * @param userId         被踢用户ID
     * @param deviceTypeCode 设备类型code（ImTerminalType.getCode()）
     * @param reason         触发原因（device_offline）
     */
    private void publishKickEvent(String userId, Integer deviceTypeCode, String reason) {
        try {
            String eventJson = KickEvent.toJson(userId, deviceTypeCode, reason);
            long subscribers = redissonUtils.publish(ImConstant.RedisKeyConstant.KICK_TOPIC, eventJson);
            log.info("踢线事件已发布，userId: {}, deviceType: {}, reason: {}, 订阅者数: {}",
                    userId, deviceTypeCode, reason, subscribers);
        } catch (Exception e) {
            log.error("发布踢线事件失败，userId: {}, deviceType: {}, reason: {}", userId, deviceTypeCode, reason, e);
        }
    }
}
