package com.xzll.console.security;

import com.xzll.console.entity.AdminDO;
import com.xzll.console.entity.AdminRoleDO;
import com.xzll.console.mapper.AdminMapper;
import com.xzll.console.mapper.AdminRoleMapper;
import com.xzll.console.util.JwtUtil;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletRequest;
import jakarta.servlet.ServletResponse;
import jakarta.servlet.http.HttpServletRequest;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;

import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class AdminAuthenticationFilterTest {

    private JwtUtil jwtUtil;
    private AdminMapper adminMapper;
    private AdminRoleMapper adminRoleMapper;
    private AdminAuthenticationFilter filter;

    @BeforeEach
    void setUp() {
        jwtUtil = new JwtUtil("test-only-jwt-secret-key-for-console-filter-tests", 60_000L);
        adminMapper = mock(AdminMapper.class);
        adminRoleMapper = mock(AdminRoleMapper.class);
        filter = new AdminAuthenticationFilter(jwtUtil, adminMapper, adminRoleMapper);
    }

    @Test
    void protectedEndpointWithoutTokenReturnsUnauthorized() throws Exception {
        MockHttpServletRequest request = request("GET", "/api/admin/dashboard/stats");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(401, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void messageHistoryWithoutTokenReturnsUnauthorized() throws Exception {
        MockHttpServletRequest request = request("GET", "/api/c2c/message/history/page");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(401, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void operatorMayReadMessageHistory() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "GET", "/api/c2c/message/history/search", "OP001", "OPERATOR");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(200, response.getStatus());
        assertTrue(chain.called);
        assertEquals("OP001", chain.adminId.get());
    }

    @Test
    void adminMayReadMessageStatistics() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "GET", "/api/c2c/message/statistics", "ADMIN001", "ADMIN");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(200, response.getStatus());
        assertTrue(chain.called);
        assertEquals("ADMIN001", chain.adminId.get());
    }

    @Test
    void protectedEndpointWithInvalidTokenReturnsUnauthorized() throws Exception {
        MockHttpServletRequest request = request("GET", "/api/admin/dashboard/stats");
        request.addHeader("Authorization", "Bearer not-a-valid-jwt");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(401, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void protectedEndpointWithExpiredTokenReturnsUnauthorized() throws Exception {
        // 用负过期时间单独签发（签名密钥与过滤器一致，仅 exp 已过期）
        JwtUtil expiredJwtUtil = new JwtUtil("test-only-jwt-secret-key-for-console-filter-tests", -1_000L);
        stubCurrentAdmin("ADMIN001", "ADMIN");
        MockHttpServletRequest request = request("GET", "/api/admin/dashboard/stats");
        request.addHeader("Authorization", "Bearer "
                + expiredJwtUtil.generateToken("ADMIN001", "admin001", "ADMIN"));
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(401, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void verifiedTokenOverridesForgedAdminHeader() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "POST", "/api/admin/topic/1/status", "ADMIN001", "ADMIN");
        request.addHeader("X-Admin-Id", "FORGED");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(200, response.getStatus());
        assertTrue(chain.called);
        assertEquals("ADMIN001", chain.adminId.get());
    }

    @Test
    void operatorMayReadAdminEndpoint() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "GET", "/api/admin/report/page", "OP001", "OPERATOR");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(200, response.getStatus());
        assertTrue(chain.called);
        assertEquals("OP001", chain.adminId.get());
    }

    @Test
    void operatorMayUsePostEndpointThatOnlyQueriesData() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "POST", "/api/admin/user/page", "OP001", "OPERATOR");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(200, response.getStatus());
        assertTrue(chain.called);
        assertEquals("OP001", chain.adminId.get());
    }

    @Test
    void operatorWriteReturnsForbidden() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "POST", "/api/admin/ban/user/1001", "OP001", "OPERATOR");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(403, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void tokenRoleClaimAloneCannotAuthorizeWrite() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "POST", "/api/admin/ban/user/1001", "ADMIN001", "ADMIN", "OPERATOR");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(403, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void disabledAdminCannotUseStillValidToken() throws Exception {
        stubCurrentAdmin("ADMIN001", "ADMIN", 0, 1);
        MockHttpServletRequest request = request("GET", "/api/admin/dashboard/stats");
        request.addHeader("Authorization", "Bearer "
                + jwtUtil.generateToken("ADMIN001", "admin001", "ADMIN"));
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(401, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void disabledCurrentRoleFailsClosed() throws Exception {
        stubCurrentAdmin("ADMIN001", "ADMIN", 1, 0);
        MockHttpServletRequest request = request("GET", "/api/admin/dashboard/stats");
        request.addHeader("Authorization", "Bearer "
                + jwtUtil.generateToken("ADMIN001", "admin001", "ADMIN"));
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(403, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void operatorPermissionAccessReturnsForbidden() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "GET", "/api/permission/required", "OP001", "OPERATOR");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(403, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void operatorMayLogout() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "POST", "/api/admin/auth/logout", "OP001", "OPERATOR");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(200, response.getStatus());
        assertTrue(chain.called);
    }

    @Test
    void adminAndSuperAdminMayUsePermissionConfiguration() throws Exception {
        for (String role : new String[]{"ADMIN", "SUPER_ADMIN"}) {
            MockHttpServletRequest request = authorizedRequest(
                    "POST", "/api/permission/set", role + "001", role);
            MockHttpServletResponse response = new MockHttpServletResponse();
            RecordingChain chain = new RecordingChain();

            filter.doFilter(request, response, chain);

            assertEquals(200, response.getStatus(), role);
            assertTrue(chain.called, role);
            assertEquals(role + "001", chain.adminId.get(), role);
        }
    }

    @Test
    void unknownRoleFailsClosed() throws Exception {
        MockHttpServletRequest request = authorizedRequest(
                "GET", "/api/admin/dashboard/stats", "UNKNOWN001", "UNKNOWN");
        MockHttpServletResponse response = new MockHttpServletResponse();
        RecordingChain chain = new RecordingChain();

        filter.doFilter(request, response, chain);

        assertEquals(403, response.getStatus());
        assertFalse(chain.called);
    }

    @Test
    void loginAndOptionsDoNotRequireToken() throws Exception {
        for (MockHttpServletRequest request : new MockHttpServletRequest[]{
                request("POST", "/api/admin/auth/login"),
                request("OPTIONS", "/api/admin/topic/1/status")}) {
            MockHttpServletResponse response = new MockHttpServletResponse();
            RecordingChain chain = new RecordingChain();

            filter.doFilter(request, response, chain);

            assertEquals(200, response.getStatus());
            assertTrue(chain.called);
        }
    }

    private MockHttpServletRequest authorizedRequest(
            String method, String path, String adminId, String roleCode) {
        return authorizedRequest(method, path, adminId, roleCode, roleCode);
    }

    private MockHttpServletRequest authorizedRequest(
            String method, String path, String adminId, String tokenRole, String currentRole) {
        stubCurrentAdmin(adminId, currentRole);
        MockHttpServletRequest request = request(method, path);
        request.addHeader("Authorization",
                "Bearer " + jwtUtil.generateToken(adminId, adminId.toLowerCase(), tokenRole));
        return request;
    }

    private void stubCurrentAdmin(String adminId, String currentRole) {
        stubCurrentAdmin(adminId, currentRole, 1, 1);
    }

    private void stubCurrentAdmin(
            String adminId, String currentRole, int adminStatus, int roleStatus) {
        AdminDO admin = new AdminDO();
        admin.setAdminId(adminId);
        admin.setUsername(adminId.toLowerCase());
        admin.setRoleId(1L);
        admin.setStatus(adminStatus);
        AdminRoleDO role = new AdminRoleDO();
        role.setId(1L);
        role.setRoleCode(currentRole);
        role.setStatus(roleStatus);
        when(adminMapper.selectOne(any())).thenReturn(admin);
        when(adminRoleMapper.selectById(1L)).thenReturn(role);
    }

    private MockHttpServletRequest request(String method, String path) {
        MockHttpServletRequest request = new MockHttpServletRequest(method, path);
        request.setRequestURI(path);
        return request;
    }

    private static final class RecordingChain implements FilterChain {
        private boolean called;
        private final AtomicReference<String> adminId = new AtomicReference<>();

        @Override
        public void doFilter(ServletRequest request, ServletResponse response) {
            called = true;
            adminId.set(((HttpServletRequest) request).getHeader("X-Admin-Id"));
        }
    }
}
