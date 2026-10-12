package com.xzll.auth.controller;

import com.xzll.auth.service.TokenStoreHelper;
import com.xzll.auth.service.UserService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.Test;
import org.redisson.api.RKeys;
import org.redisson.api.RedissonClient;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.argThat;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

/**
 * 注销账号端点（POST /user/delete，ch7 账号管理）单测
 * <p>
 * 风格对齐 im-business GroupControllerResponseTest：无 Spring 上下文，纯 Mockito，
 * 匿名子类覆写 getCurrentUserIdWithValidation 模拟网关注入的 userId（防越权注销他人账号）。
 */
class UserControllerDeleteTest {

    private UserController newController(String userId,
                                        UserService userService,
                                        RedissonUtils redissonUtils,
                                        RedissonClient redissonClient) {
        return newController(userId, userService, redissonUtils, redissonClient, mock(TokenStoreHelper.class));
    }

    private UserController newController(String userId,
                                        UserService userService,
                                        RedissonUtils redissonUtils,
                                        RedissonClient redissonClient,
                                        TokenStoreHelper tokenStoreHelper) {
        UserController controller = new UserController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return userId;
            }
        };
        ReflectionTestUtils.setField(controller, "userService", userService);
        ReflectionTestUtils.setField(controller, "redissonUtils", redissonUtils);
        ReflectionTestUtils.setField(controller, "redissonClient", redissonClient);
        ReflectionTestUtils.setField(controller, "tokenStoreHelper", tokenStoreHelper);
        return controller;
    }

    /** 成功路径：删用户数据 + 删该用户所有 token + 发布踢线事件 */
    @Test
    void deleteAccount_shouldDeleteUserAndTokensAndPublishKick() {
        UserService userService = mock(UserService.class);
        RedissonUtils redissonUtils = mock(RedissonUtils.class);
        RedissonClient redissonClient = mock(RedissonClient.class);
        TokenStoreHelper tokenStoreHelper = mock(TokenStoreHelper.class);

        when(userService.deleteUser("user-1")).thenReturn(true);
        when(tokenStoreHelper.listTokenKeys("user-1", null))
                .thenReturn(List.of("userLogin:token:user-1:1:abc", "userLogin:token:user-1:4:def"));

        UserController controller = newController("user-1", userService, redissonUtils, redissonClient, tokenStoreHelper);

        WebBaseResponse<String> response = controller.deleteAccount();

        assertEquals(1, response.getCode());
        verify(userService).deleteUser("user-1");
        // 删除该用户全部设备类型的 token（一条 pattern 覆盖全端）
        verify(redissonUtils).deleteKeys("userLogin:token:user-1:1:abc", "userLogin:token:user-1:4:def");
        // 发布全端踢线事件：Hutool 序列化省略 null 字段，JSON 无 deviceType 即全端语义（与 batchLogout 一致）
        verify(redissonUtils).publish(eq(ImConstant.RedisKeyConstant.KICK_TOPIC),
                argThat(json -> json.contains("\"userId\":\"user-1\"")
                        && json.contains("account_deleted")
                        && !json.contains("deviceType")));
    }

    /** 未登录（网关注入 userId 为空）：拒绝并返回 -200，不碰服务层 */
    @Test
    void deleteAccount_shouldRejectWhenNotLoggedIn() {
        UserService userService = mock(UserService.class);
        RedissonUtils redissonUtils = mock(RedissonUtils.class);

        UserController controller = newController(null, userService, redissonUtils, null);

        WebBaseResponse<String> response = controller.deleteAccount();

        assertEquals(-200, response.getCode());
        assertTrue(response.getMsg().contains("未登录"));
        verifyNoInteractions(userService);
        verify(redissonUtils, never()).publish(anyString(), anyString());
    }

    /** deleteUser 抛异常：返回 -200，且不发踢线事件 */
    @Test
    void deleteAccount_shouldReturnMinus200WhenDeleteUserThrows() {
        UserService userService = mock(UserService.class);
        RedissonUtils redissonUtils = mock(RedissonUtils.class);

        when(userService.deleteUser("user-1")).thenThrow(new RuntimeException("数据库异常"));

        UserController controller = newController("user-1", userService, redissonUtils, null);

        WebBaseResponse<String> response = controller.deleteAccount();

        assertEquals(-200, response.getCode());
        assertTrue(response.getMsg().contains("注销失败"));
        verify(redissonUtils, never()).publish(anyString(), anyString());
    }

    /** 边界：deleteUser 返回 false（用户不存在/已注销）→ -200 */
    @Test
    void deleteAccount_shouldReturnMinus200WhenUserNotExists() {
        UserService userService = mock(UserService.class);
        RedissonUtils redissonUtils = mock(RedissonUtils.class);

        when(userService.deleteUser("user-1")).thenReturn(false);

        UserController controller = newController("user-1", userService, redissonUtils, null);

        WebBaseResponse<String> response = controller.deleteAccount();

        assertEquals(-200, response.getCode());
        assertTrue(response.getMsg().contains("注销失败"));
        verify(redissonUtils, never()).publish(anyString(), anyString());
    }
}
