package com.xzll.auth.controller;

import com.xzll.auth.config.Oauth2Config;
import com.xzll.auth.service.TokenStoreHelper;
import com.xzll.auth.domain.DeviceInfo;
import com.xzll.auth.domain.DeviceOfflineRequest;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.Test;
import org.redisson.api.RKeys;
import org.redisson.api.RedissonClient;
import org.springframework.test.util.ReflectionTestUtils;

import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.List;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.argThat;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

/**
 * 设备管理端点（GET /api/device/list、POST /api/device/offline，ch7 设备管理）单测
 * <p>
 * 风格对齐 UserControllerDeleteTest：无 Spring 上下文，纯 Mockito，
 * 匿名子类覆写 getCurrentUserIdWithValidation 模拟网关注入的 userId（防越权踢他人设备）。
 */
class DeviceControllerTest {

    private DeviceController newController(String userId,
                                           RedissonUtils redissonUtils,
                                           RedissonClient redissonClient,
                                           Oauth2Config oauth2Config) {
        return newController(userId, redissonUtils, redissonClient, oauth2Config, mock(TokenStoreHelper.class));
    }

    private DeviceController newController(String userId,
                                           RedissonUtils redissonUtils,
                                           RedissonClient redissonClient,
                                           Oauth2Config oauth2Config,
                                           TokenStoreHelper tokenStoreHelper) {
        DeviceController controller = new DeviceController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return userId;
            }
        };
        ReflectionTestUtils.setField(controller, "redissonUtils", redissonUtils);
        ReflectionTestUtils.setField(controller, "redissonClient", redissonClient);
        ReflectionTestUtils.setField(controller, "oauth2Config", oauth2Config);
        ReflectionTestUtils.setField(controller, "tokenStoreHelper", tokenStoreHelper);
        return controller;
    }

    // ==================== GET /api/device/list ====================

    /** 成功路径：扫出多端 key，按端聚合去重，online 恒为 true，文案映射正确 */
    @Test
    void listDevices_shouldAggregateByDeviceTypeAndMarkOnline() {
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);
        Oauth2Config oauth2Config = mock(Oauth2Config.class);
        RKeys rKeys = mock(RKeys.class);

        // 端1两个key（验证同端去重）+ 端2一个key（ch08压力：来源改为 token 索引）
        TokenStoreHelper tokenStoreHelper = mock(TokenStoreHelper.class);
        when(tokenStoreHelper.listTokenKeys("user-1", null))
                .thenReturn(List.of("userLogin:token:user-1:1:aaa", "userLogin:token:user-1:1:bbb",
                        "userLogin:token:user-1:4:ccc"));
        when(oauth2Config.getTokenTimeOut()).thenReturn(7200);
        when(redissonUtils.getExpire(anyString(), any(TimeUnit.class))).thenReturn(3600_000L); // 剩余1小时

        DeviceController controller = newController("user-1", redissonUtils, redissonClient, oauth2Config, tokenStoreHelper);

        WebBaseResponse<List<DeviceInfo>> response = controller.listDevices();

        assertEquals(1, response.getCode());
        List<DeviceInfo> devices = response.getData();
        assertEquals(2, devices.size(), "同端多个key应聚合成一条");
        DeviceInfo android = devices.stream().filter(d -> d.getDeviceTypeCode() == 1).findFirst().orElseThrow();
        DeviceInfo web = devices.stream().filter(d -> d.getDeviceTypeCode() == 4).findFirst().orElseThrow();
        assertEquals("Android", android.getDeviceType());
        assertEquals("Android", android.getOsLabel());
        assertEquals("Web", web.getDeviceType());
        assertTrue(android.isOnline(), "key存在即在线上，当前设备必然在列表内");
        // lastActiveTime：剩余TTL 1小时 / 总过期 7200秒 -> 创建时间 = now - 1小时，格式 yyyy-MM-dd HH:mm:ss
        assertTrue(android.getLastActiveTime().matches("\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2}"));
        long expected = System.currentTimeMillis() - 3600_000L;
        assertTrue(Math.abs(parseTime(android.getLastActiveTime()) - expected) < 5_000L,
                "lastActiveTime应约等于创建时间（now-1h），实际: " + android.getLastActiveTime());
    }

    /** 未登录（网关注入 userId 为空）：拒绝返回 -200，不碰 Redis */
    @Test
    void listDevices_shouldRejectWhenNotLoggedIn() {
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);

        DeviceController controller = newController(null, redissonUtils, redissonClient, null);

        WebBaseResponse<List<DeviceInfo>> response = controller.listDevices();

        assertEquals(-200, response.getCode());
        assertTrue(response.getMsg().contains("未登录"));
        verifyNoInteractions(redissonUtils, redissonClient);
    }

    /** 无法解析设备类型的异常 key：跳过不报错 */
    @Test
    void listDevices_shouldSkipKeysWithoutDeviceType() {
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);
        RKeys rKeys = mock(RKeys.class);

        TokenStoreHelper tokenStoreHelper = mock(TokenStoreHelper.class);
        when(tokenStoreHelper.listTokenKeys("user-1", null))
                .thenReturn(List.of("userLogin:token:user-1")); // 结构残缺，无法解析设备类型

        DeviceController controller = newController("user-1", redissonUtils, redissonClient, null, tokenStoreHelper);

        WebBaseResponse<List<DeviceInfo>> response = controller.listDevices();

        assertEquals(1, response.getCode());
        assertTrue(response.getData().isEmpty());
    }

    // ==================== POST /api/device/offline ====================

    /** 成功路径：只删指定端的全部 key + 发布该端踢线事件 */
    @Test
    void offlineDevice_shouldDeleteOnlyTargetDeviceAndPublishKick() {
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);
        RKeys rKeys = mock(RKeys.class);

        TokenStoreHelper tokenStoreHelper = mock(TokenStoreHelper.class);
        when(tokenStoreHelper.listTokenKeys("user-1", 1))
                .thenReturn(List.of("userLogin:token:user-1:1:aaa", "userLogin:token:user-1:1:bbb"));

        DeviceController controller = newController("user-1", redissonUtils, redissonClient, null, tokenStoreHelper);
        DeviceOfflineRequest request = new DeviceOfflineRequest();
        request.setDeviceTypeCode(1);

        WebBaseResponse<String> response = controller.offlineDevice(request);

        assertEquals(1, response.getCode());
        // 只删端1的 key：索引按端过滤，不碰其他端
        verify(redissonUtils).deleteKeys("userLogin:token:user-1:1:aaa", "userLogin:token:user-1:1:bbb");
        verify(tokenStoreHelper).forgetTokenKeys(eq("user-1"),
                argThat(l -> l != null && l.size() == 2 && l.contains("userLogin:token:user-1:1:aaa")));
        // 发布仅该端的踢线事件（deviceType=1, reason=device_offline）
        verify(redissonUtils).publish(eq(ImConstant.RedisKeyConstant.KICK_TOPIC),
                argThat(json -> json.contains("\"userId\":\"user-1\"")
                        && json.contains("\"deviceType\":1")
                        && json.contains("device_offline")));
    }

    /** 该端无有效 token：返回成功但提示无 token，仍发布踢线事件（僵尸连接场景，与 logout 语义一致） */
    @Test
    void offlineDevice_shouldSucceedWithNoTokenMessageWhenNoKeys() {
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);
        RKeys rKeys = mock(RKeys.class);

        TokenStoreHelper tokenStoreHelper = mock(TokenStoreHelper.class);
        when(tokenStoreHelper.listTokenKeys("user-1", 2)).thenReturn(List.of());

        DeviceController controller = newController("user-1", redissonUtils, redissonClient, null, tokenStoreHelper);
        DeviceOfflineRequest request = new DeviceOfflineRequest();
        request.setDeviceTypeCode(2);

        WebBaseResponse<String> response = controller.offlineDevice(request);

        assertEquals(1, response.getCode());
        assertTrue(response.getMsg().contains("无有效token"));
        verify(redissonUtils, never()).deleteKeys(any(String[].class));
    }

    /** deviceTypeCode 未传：拒绝返回 -200，不扫 Redis */
    @Test
    void offlineDevice_shouldRejectWhenDeviceTypeCodeMissing() {
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);

        DeviceController controller = newController("user-1", redissonUtils, redissonClient, null);

        WebBaseResponse<String> response = controller.offlineDevice(new DeviceOfflineRequest());

        assertEquals(-200, response.getCode());
        assertTrue(response.getMsg().contains("设备类型参数不能为空"));
        verifyNoInteractions(redissonUtils, redissonClient);
    }

    /** 非法设备类型（不在 1-4 范围）：拒绝返回 -200，不扫 Redis */
    @Test
    void offlineDevice_shouldRejectUnsupportedDeviceType() {
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);

        DeviceController controller = newController("user-1", redissonUtils, redissonClient, null);
        DeviceOfflineRequest request = new DeviceOfflineRequest();
        request.setDeviceTypeCode(99);

        WebBaseResponse<String> response = controller.offlineDevice(request);

        assertEquals(-200, response.getCode());
        assertTrue(response.getMsg().contains("不支持的设备类型"));
        verifyNoInteractions(redissonUtils, redissonClient);
    }

    /** 未登录（网关注入 userId 为空）：拒绝返回 -200，防未认证操作 */
    @Test
    void offlineDevice_shouldRejectWhenNotLoggedIn() {
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);

        DeviceController controller = newController(null, redissonUtils, redissonClient, null);
        DeviceOfflineRequest request = new DeviceOfflineRequest();
        request.setDeviceTypeCode(1);

        WebBaseResponse<String> response = controller.offlineDevice(request);

        assertEquals(-200, response.getCode());
        assertTrue(response.getMsg().contains("未登录"));
        verifyNoInteractions(redissonUtils, redissonClient);
    }

    // ==================== getDeviceTypeLabel 纯函数 ====================

    @Test
    void getDeviceTypeLabel_shouldMapAllSupportedAndUnknownCodes() {
        assertEquals("Android", DeviceController.getDeviceTypeLabel(1));
        assertEquals("iOS", DeviceController.getDeviceTypeLabel(2));
        assertEquals("小程序", DeviceController.getDeviceTypeLabel(3));
        assertEquals("Web", DeviceController.getDeviceTypeLabel(4));
        assertEquals("未知设备", DeviceController.getDeviceTypeLabel(5));
        assertEquals("未知设备", DeviceController.getDeviceTypeLabel(0));
        assertEquals("未知设备", DeviceController.getDeviceTypeLabel(-1));
    }

    private long parseTime(String timeStr) {
        try {
            return new SimpleDateFormat("yyyy-MM-dd HH:mm:ss").parse(timeStr).getTime();
        } catch (Exception e) {
            throw new AssertionError("时间格式不合法: " + timeStr, e);
        }
    }
}
