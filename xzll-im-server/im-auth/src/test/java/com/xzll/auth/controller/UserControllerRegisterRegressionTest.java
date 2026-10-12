package com.xzll.auth.controller;

import com.xzll.auth.domain.UserDTO;
import com.xzll.auth.service.UserService;
import com.xzll.auth.service.VerifyCodeService;
import com.xzll.common.pojo.base.WebBaseResponse;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.InOrder;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 普通注册回归（pressure-test-data-api-v1）：专用入口绕过验证码的同时，
 * `/user/register` 的验证码强制语义必须原样保留——校验先于 registerUser。
 * 纯 Mockito（风格对齐 UserControllerDeleteTest），无 Spring 上下文。
 */
class UserControllerRegisterRegressionTest {

    private UserService userService;
    private VerifyCodeService verifyCodeService;
    private UserController controller;

    @BeforeEach
    void setUp() {
        userService = mock(UserService.class);
        verifyCodeService = mock(VerifyCodeService.class);
        controller = new UserController();
        ReflectionTestUtils.setField(controller, "userService", userService);
        ReflectionTestUtils.setField(controller, "verifyCodeService", verifyCodeService);
    }

    private UserDTO dto() {
        UserDTO dto = new UserDTO();
        dto.setUserName("normal_user");
        dto.setPassword("Passw0rd9");
        dto.setPhone("13800000099");
        dto.setVerifyCode("123456");
        return dto;
    }

    @Test
    void invalidVerifyCodeBlocksRegistration() {
        doThrow(new IllegalArgumentException("验证码错误"))
                .when(verifyCodeService).validateCode("13800000099", "123456");

        WebBaseResponse<String> resp = controller.register(dto());

        assertEquals(-200, resp.getCode());
        verify(userService, never()).registerUser(any());
    }

    @Test
    void happyPathValidatesCodeBeforeRegister() {
        when(verifyCodeService.validateCode("13800000099", "123456")).thenReturn(true);
        when(userService.registerUser(any(UserDTO.class))).thenReturn(true);

        WebBaseResponse<String> resp = controller.register(dto());

        assertEquals(1, resp.getCode());
        // 顺序契约：验证码校验先于注册业务
        InOrder order = inOrder(verifyCodeService, userService);
        order.verify(verifyCodeService).validateCode("13800000099", "123456");
        order.verify(userService).registerUser(any(UserDTO.class));
    }
}
