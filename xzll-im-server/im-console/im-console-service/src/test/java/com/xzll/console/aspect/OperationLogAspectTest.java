package com.xzll.console.aspect;

import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.console.annotation.OperationLog;
import com.xzll.console.service.OperationLogService;
import com.xzll.console.util.ClientIpResolver;
import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.reflect.MethodSignature;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.test.util.ReflectionTestUtils;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

import java.lang.reflect.Method;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class OperationLogAspectTest {

    private OperationLogService operationLogService;
    private OperationLogAspect aspect;

    @BeforeEach
    void setUp() {
        operationLogService = mock(OperationLogService.class);
        aspect = new OperationLogAspect();
        ReflectionTestUtils.setField(aspect, "operationLogService", operationLogService);
        ReflectionTestUtils.setField(aspect, "clientIpResolver",
                new ClientIpResolver(ClientIpResolver.DEFAULT_TRUSTED_PROXIES));

        MockHttpServletRequest request = new MockHttpServletRequest();
        request.addHeader("X-Admin-Id", "admin-1");
        request.addHeader("X-Admin-Name", "管理员");
        request.setRemoteAddr("127.0.0.2");
        RequestContextHolder.setRequestAttributes(new ServletRequestAttributes(request));
    }

    @AfterEach
    void tearDown() {
        RequestContextHolder.resetRequestAttributes();
    }

    @Test
    void errorResponseIsRecordedAsFailedWithoutExposingResponseMessage() throws Throwable {
        ProceedingJoinPoint pjp = mock(ProceedingJoinPoint.class);
        MethodSignature signature = mock(MethodSignature.class);
        Method method = AuditedEndpoint.class.getDeclaredMethod("update", Long.class);

        when(pjp.getSignature()).thenReturn(signature);
        when(signature.getMethod()).thenReturn(method);
        when(pjp.getArgs()).thenReturn(new Object[]{7L});
        when(pjp.proceed()).thenReturn(WebBaseResponse.returnResultError("database password leaked"));

        Object returned = aspect.recordLog(pjp);

        assertEquals(-200, ((WebBaseResponse<?>) returned).getCode());
        ArgumentCaptor<String> resultCaptor = ArgumentCaptor.forClass(String.class);
        verify(operationLogService).recordLog(
                eq("admin-1"), eq("管理员"), eq("TEST_UPDATE"), eq("item"), eq("7"),
                eq("测试更新"), eq("127.0.0.2"), any(), resultCaptor.capture());
        assertEquals("FAILED", resultCaptor.getValue());
    }

    @Test
    void forgedForwardedForFromUntrustedPeerIsNotAudited() throws Throwable {
        // 直连（公网 remoteAddr）+ 伪造 XFF：审计 IP 必须是 remoteAddr，不是伪造值
        MockHttpServletRequest request = new MockHttpServletRequest();
        request.addHeader("X-Admin-Id", "admin-1");
        request.setRemoteAddr("203.0.113.9");
        request.addHeader("X-Forwarded-For", "1.2.3.4");
        RequestContextHolder.setRequestAttributes(new ServletRequestAttributes(request));

        try {
            runAuditedEndpoint();

            verify(operationLogService).recordLog(
                    eq("admin-1"), eq(null), eq("TEST_UPDATE"), eq("item"), eq("7"),
                    eq("测试更新"), eq("203.0.113.9"), any(), eq("SUCCESS"));
        } finally {
            RequestContextHolder.resetRequestAttributes();
        }
    }

    @Test
    void trustedProxyAppendedAddressWinsInAuditIp() throws Throwable {
        // 同机 nginx（回环 remoteAddr，默认可信）追加真实来源在 XFF 最右：
        // 客户端伪造的左侧历史条目不采信，审计记录 nginx 追加的真实来源
        MockHttpServletRequest request = new MockHttpServletRequest();
        request.addHeader("X-Admin-Id", "admin-1");
        request.setRemoteAddr("127.0.0.1");
        request.addHeader("X-Forwarded-For", "1.2.3.4, 198.51.100.7");
        RequestContextHolder.setRequestAttributes(new ServletRequestAttributes(request));

        try {
            runAuditedEndpoint();

            verify(operationLogService).recordLog(
                    eq("admin-1"), eq(null), eq("TEST_UPDATE"), eq("item"), eq("7"),
                    eq("测试更新"), eq("198.51.100.7"), any(), eq("SUCCESS"));
        } finally {
            RequestContextHolder.resetRequestAttributes();
        }
    }

    private void runAuditedEndpoint() throws Throwable {
        ProceedingJoinPoint pjp = mock(ProceedingJoinPoint.class);
        MethodSignature signature = mock(MethodSignature.class);
        Method method = AuditedEndpoint.class.getDeclaredMethod("update", Long.class);

        when(pjp.getSignature()).thenReturn(signature);
        when(signature.getMethod()).thenReturn(method);
        when(pjp.getArgs()).thenReturn(new Object[]{7L});
        when(pjp.proceed()).thenReturn(WebBaseResponse.returnResultSuccess());

        Object returned = aspect.recordLog(pjp);
        assertEquals(1, ((WebBaseResponse<?>) returned).getCode());
    }

    private static class AuditedEndpoint {
        @OperationLog(operationType = "TEST_UPDATE", targetType = "item", description = "测试更新")
        @SuppressWarnings("unused")
        public WebBaseResponse<Void> update(Long id) {
            return WebBaseResponse.returnResultSuccess();
        }
    }
}
