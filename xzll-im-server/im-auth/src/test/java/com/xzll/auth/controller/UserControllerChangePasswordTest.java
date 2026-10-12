package com.xzll.auth.controller;

import com.xzll.auth.domain.ChangePasswordRequest;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.auth.service.UserService;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-16 修改密码凭据迁移单测（CWE-598）：body 优先、query 兜底（过渡兼容）。
 * 走查12项#3：X-User-Id 身份头强制校验三态（本人成功 / 伪造他人拒 / 缺头拒），
 * 关闭 body 伪造 userId 越权改密的 IDOR 面。
 */
class UserControllerChangePasswordTest {

    private UserController newController(UserService userService) {
        UserController controller = new UserController();
        ReflectionTestUtils.setField(controller, "userService", userService);
        return controller;
    }

    /** body 路径：凭据走 JSON body + 网关身份头一致 → 成功 */
    @Test
    void sec16_bodyPathAccepted() {
        UserService userService = mock(UserService.class);
        when(userService.updatePassword(eq("111"), eq("oldPass123"), eq("newPass456"))).thenReturn(true);

        ChangePasswordRequest body = new ChangePasswordRequest();
        body.setUserId("111");
        body.setOldPassword("oldPass123");
        body.setNewPassword("newPass456");

        WebBaseResponse<String> resp = newController(userService)
                .changePassword(body, null, null, null, null, "111");

        assertEquals(1, resp.getCode());
        verify(userService).updatePassword("111", "oldPass123", "newPass456");
    }

    /** query 兜底：旧客户端 query 形态过渡期仍可用（身份头一致） */
    @Test
    void sec16_queryFallbackStillWorks() {
        UserService userService = mock(UserService.class);
        when(userService.updatePassword(eq("111"), eq("oldPass123"), eq("newPass456"))).thenReturn(true);

        WebBaseResponse<String> resp = newController(userService)
                .changePassword(null, "111", "oldPass123", "newPass456", null, "111");

        assertEquals(1, resp.getCode());
    }

    /** body 与 query 并存时 body 优先 */
    @Test
    void sec16_bodyTakesPrecedenceOverQuery() {
        UserService userService = mock(UserService.class);
        when(userService.updatePassword(eq("111"), eq("oldA"), eq("newA"))).thenReturn(true);

        ChangePasswordRequest body = new ChangePasswordRequest();
        body.setUserId("111");
        body.setOldPassword("oldA");
        body.setNewPassword("newA");

        WebBaseResponse<String> resp = newController(userService)
                .changePassword(body, "999", "ignoredOld", "ignoredNew", null, "111");

        assertEquals(1, resp.getCode());
        verify(userService).updatePassword(eq("111"), eq("oldA"), eq("newA"));
    }

    /** body+query 均缺失 → 参数校验拒绝 */
    @Test
    void sec16_missingParamsRejected() {
        UserService userService = mock(UserService.class);

        WebBaseResponse<String> resp = newController(userService)
                .changePassword(null, null, null, null, null, "111");

        assertEquals(-200, resp.getCode());
    }

    // ==================== 走查12项#3：身份头三态 ====================

    /** body 伪造他人 userId（与 X-User-Id 不一致）→ 拒绝且不触发更新（IDOR 关闭） */
    @Test
    void r12_forgeOtherUserId_rejected() {
        UserService userService = mock(UserService.class);

        ChangePasswordRequest body = new ChangePasswordRequest();
        body.setUserId("222");
        body.setOldPassword("anyOld1");
        body.setNewPassword("anyNew2");

        WebBaseResponse<String> resp = newController(userService)
                .changePassword(body, null, null, null, null, "111");

        org.junit.jupiter.api.Assertions.assertNotEquals(1, resp.getCode());
        verify(userService, never()).updatePassword(org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.anyString(), org.mockito.ArgumentMatchers.anyString());
    }

    /** 缺少 X-User-Id 身份头 → 拒绝（密钥持有者也不得无身份改密） */
    @Test
    void r12_missingIdentityHeader_rejected() {
        UserService userService = mock(UserService.class);

        ChangePasswordRequest body = new ChangePasswordRequest();
        body.setUserId("111");
        body.setOldPassword("oldPass123");
        body.setNewPassword("newPass456");

        WebBaseResponse<String> resp = newController(userService)
                .changePassword(body, null, null, null, null, null);

        org.junit.jupiter.api.Assertions.assertNotEquals(1, resp.getCode());
        verify(userService, never()).updatePassword(org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.anyString(), org.mockito.ArgumentMatchers.anyString());
    }
}
