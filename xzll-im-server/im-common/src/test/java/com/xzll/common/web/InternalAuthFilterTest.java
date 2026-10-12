package com.xzll.common.web;

import jakarta.servlet.FilterChain;
import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;

/**
 * SEC-24 服务间内部鉴权过滤器单测：
 * 无密钥/错密钥 → 401；对密钥 → 放行；未配置 fail-open；auth 公开端点豁免。
 */
class InternalAuthFilterTest {

    private static final String KEY = "test-internal-key-123";

    private FilterChain chain = mock(FilterChain.class);
    private MockHttpServletResponse response = new MockHttpServletResponse();

    private boolean chainCalled() {
        return response.getStatus() != 401;
    }

    private int runFilter(InternalAuthFilter filter, String uri, String presentedKey) throws Exception {
        MockHttpServletRequest request = new MockHttpServletRequest("GET", uri);
        request.setRequestURI(uri);
        if (presentedKey != null) {
            request.addHeader(InternalAuthFilter.INTERNAL_KEY_HEADER, presentedKey);
        }
        MockHttpServletResponse resp = new MockHttpServletResponse();
        FilterChain c = mock(FilterChain.class);
        filter.doFilter(request, resp, c);
        return resp.getStatus();
    }

    /** 有配置 + 无密钥 → 401 */
    @Test
    void sec24_missingKeyRejected() throws Exception {
        InternalAuthFilter filter = new InternalAuthFilter(() -> KEY, u -> false);

        assertEquals(401, runFilter(filter, "/api/device/list", null));
    }

    /** 有配置 + 错密钥 → 401 */
    @Test
    void sec24_wrongKeyRejected() throws Exception {
        InternalAuthFilter filter = new InternalAuthFilter(() -> KEY, u -> false);

        assertEquals(401, runFilter(filter, "/api/c2c/msg/chat/x", "wrong-key"));
    }

    /** 有配置 + 对密钥 → 放行（模拟网关注入后的下游视角） */
    @Test
    void sec24_matchingKeyPasses() throws Exception {
        InternalAuthFilter filter = new InternalAuthFilter(() -> KEY, u -> false);

        assertEquals(200, runFilter(filter, "/api/c2c/msg/chat/x", KEY));
    }

    /** 未配置密钥 → fail-open 放行（保护未生效=行为同现状，不比现状更坏） */
    @Test
    void sec24_unconfiguredFailsOpen() throws Exception {
        InternalAuthFilter filter = new InternalAuthFilter(() -> "", u -> false);

        assertEquals(200, runFilter(filter, "/api/device/list", null));
    }

    /** auth 公开端点豁免：登录/注册/验证码/密钥分发/actuator 无密钥放行 */
    @Test
    void sec24_authPublicEndpointsExempt() throws Exception {
        InternalAuthFilter filter = new InternalAuthFilter(() -> KEY, AuthExempt.predicate());

        for (String uri : List.of("/oauth/token", "/oauth/refresh", "/user/register",
                "/verify/code/send", "/rsa/publicKey", "/.well-known/jwks.json", "/actuator/health")) {
            assertEquals(200, runFilter(filter, uri, null), "应豁免: " + uri);
        }
    }

    /** auth 特例：/api/device/**（permitAll 但读 X-User-Id=SEC-24 原始面）与 /oauth/logout 不豁免 */
    @Test
    void sec24_identityReadingEndpointsNotExempt() throws Exception {
        InternalAuthFilter filter = new InternalAuthFilter(() -> KEY, AuthExempt.predicate());

        assertEquals(401, runFilter(filter, "/api/device/list", null));
        assertEquals(401, runFilter(filter, "/oauth/logout", null));
    }

    /** 豁免清单语义（源码实查）：auth permitAll 中读 X-User-Id 的路径不得进入豁免清单 */
    @Test
    void sec24_exemptListSemantics() {
        assertTrue(AuthExempt.predicate().test("/user/register"));
        assertTrue(!AuthExempt.predicate().test("/api/device/list"));
        assertTrue(!AuthExempt.predicate().test("/oauth/logout"));
        assertTrue(!AuthExempt.predicate().test("/user/update"));
    }

    private static final class AuthExempt {
        private static java.util.function.Predicate<String> predicate() {
            return uri -> uri.startsWith("/oauth/token")
                    || uri.startsWith("/oauth/refresh")
                    || uri.startsWith("/oauth/validate")
                    || uri.equals("/user/register")
                    || uri.startsWith("/verify/code/")
                    || uri.startsWith("/actuator/")
                    || uri.startsWith("/rsa/publicKey")
                    || uri.startsWith("/.well-known/jwks.json")
                    || uri.startsWith("/swagger-ui")
                    || uri.startsWith("/v3/api-docs")
                    || uri.startsWith("/swagger-resources");
        }
    }
}
