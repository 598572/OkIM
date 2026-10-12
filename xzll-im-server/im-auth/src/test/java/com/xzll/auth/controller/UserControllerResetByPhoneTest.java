package com.xzll.auth.controller;

import com.xzll.auth.domain.ResetPasswordByPhoneDTO;
import com.xzll.auth.service.UserService;
import com.xzll.auth.service.VerifyCodeService;
import com.xzll.common.pojo.base.WebBaseResponse;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 忘记密码端点（POST /user/reset-password-by-phone，ch7 账号管理）单测
 * <p>
 * 风格对齐 UserControllerDeleteTest：无 Spring 上下文，纯 Mockito。
 */
class UserControllerResetByPhoneTest {

    private UserController newController(UserService userService, VerifyCodeService verifyCodeService) {
        UserController controller = new UserController();
        ReflectionTestUtils.setField(controller, "userService", userService);
        ReflectionTestUtils.setField(controller, "verifyCodeService", verifyCodeService);
        return controller;
    }

    /** 成功路径：先校验验证码，再按手机号重置 */
    @Test
    void resetPasswordByPhone_shouldValidateCodeThenReset() {
        UserService userService = mock(UserService.class);
        VerifyCodeService verifyCodeService = mock(VerifyCodeService.class);
        when(userService.resetPasswordByPhone("13800138000", "newPass1234"))
                .thenReturn(true);

        WebBaseResponse<String> resp = newController(userService, verifyCodeService)
                .resetPasswordByPhone(new ResetPasswordByPhoneDTO("13800138000", "123456", "newPass1234"));

        assertEquals(1, resp.getCode());
        verify(verifyCodeService).validateCode("13800138000", "123456");
        verify(userService).resetPasswordByPhone("13800138000", "newPass1234");
    }

    /** 验证码错误：不应触发重置 */
    @Test
    void resetPasswordByPhone_shouldFailWhenCodeInvalid() {
        UserService userService = mock(UserService.class);
        VerifyCodeService verifyCodeService = mock(VerifyCodeService.class);
        org.mockito.Mockito.doThrow(new RuntimeException("验证码错误"))
                .when(verifyCodeService).validateCode(anyString(), anyString());

        WebBaseResponse<String> resp = newController(userService, verifyCodeService)
                .resetPasswordByPhone(new ResetPasswordByPhoneDTO("13800138000", "000000", "newPass1234"));

        assertTrue(resp.getCode() != 1);
        verify(userService, never()).resetPasswordByPhone(anyString(), anyString());
    }

    /** 手机号未注册：返回失败 */
    @Test
    void resetPasswordByPhone_shouldFailWhenPhoneNotRegistered() {
        UserService userService = mock(UserService.class);
        VerifyCodeService verifyCodeService = mock(VerifyCodeService.class);
        when(userService.resetPasswordByPhone("13800138000", "newPass1234"))
                .thenReturn(false);

        WebBaseResponse<String> resp = newController(userService, verifyCodeService)
                .resetPasswordByPhone(new ResetPasswordByPhoneDTO("13800138000", "123456", "newPass1234"));

        assertTrue(resp.getCode() != 1);
    }
}
