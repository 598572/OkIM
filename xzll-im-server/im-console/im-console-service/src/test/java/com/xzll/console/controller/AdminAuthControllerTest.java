package com.xzll.console.controller;

import com.xzll.common.exception.XzllBusinessException;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.console.dto.LoginDTO;
import com.xzll.console.service.AdminAuthService;
import com.xzll.console.util.ClientIpResolver;
import com.xzll.console.vo.LoginVO;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.test.util.ReflectionTestUtils;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * AdminAuthController 单测：
 * 1. 业务异常（用户名密码错误/账号禁用）文案原样返回
 * 2. 底层异常（数据库等）只返回固定文案，不透出异常原文
 * 3. 登录记录的来源 IP 走可信代理解析（伪造 XFF 不采信）
 */
@ExtendWith(MockitoExtension.class)
class AdminAuthControllerTest {

    @Mock
    private AdminAuthService adminAuthService;

    @InjectMocks
    private AdminAuthController controller;

    @BeforeEach
    void setUp() {
        ReflectionTestUtils.setField(controller, "clientIpResolver",
                new ClientIpResolver(ClientIpResolver.DEFAULT_TRUSTED_PROXIES));
    }

    @Test
    void businessFailureMessageIsSurfaced() {
        LoginDTO dto = new LoginDTO();
        dto.setUsername("admin");
        dto.setPassword("wrong");
        when(adminAuthService.login(any(), any()))
                .thenThrow(new XzllBusinessException("用户名或密码错误"));

        WebBaseResponse<LoginVO> response = controller.login(dto, new MockHttpServletRequest());

        assertEquals(-200, response.getCode());
        assertEquals("用户名或密码错误", response.getMsg());
    }

    @Test
    void infrastructureFailureUsesFixedMessageWithoutLeakingDetails() {
        LoginDTO dto = new LoginDTO();
        dto.setUsername("admin");
        dto.setPassword("whatever");
        when(adminAuthService.login(any(), any()))
                .thenThrow(new RuntimeException("jdbc:mysql://db-internal:3306?password=secret"));

        WebBaseResponse<LoginVO> response = controller.login(dto, new MockHttpServletRequest());

        assertEquals(-200, response.getCode());
        assertEquals("登录失败，请稍后重试", response.getMsg());
        assertFalse(response.getMsg().contains("jdbc"), "响应不得包含连接串");
        assertFalse(response.getMsg().contains("password"), "响应不得包含密码字样与值");
    }

    @Test
    void loginRecordsClientIpResolvedFromTrustedProxyChain() {
        // 同机 nginx（回环默认可信）：登录记录的来源 IP 是 nginx 追加的真实来源
        MockHttpServletRequest request = new MockHttpServletRequest();
        request.setRemoteAddr("127.0.0.1");
        request.addHeader("X-Forwarded-For", "1.2.3.4, 198.51.100.7");
        RequestContextHolder.setRequestAttributes(new ServletRequestAttributes(request));
        LoginDTO dto = new LoginDTO();
        dto.setUsername("admin");
        dto.setPassword("correct");

        try {
            controller.login(dto, request);

            verify(adminAuthService).login(eq(dto), eq("198.51.100.7"));
        } finally {
            RequestContextHolder.resetRequestAttributes();
        }
    }
}
