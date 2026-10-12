package com.xzll.console.security;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.console.entity.AdminDO;
import com.xzll.console.entity.AdminRoleDO;
import com.xzll.console.mapper.AdminMapper;
import com.xzll.console.mapper.AdminRoleMapper;
import com.xzll.console.util.JwtUtil;
import io.jsonwebtoken.Claims;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpFilter;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletRequestWrapper;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/**
 * 管理后台认证过滤器。
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
public class AdminAuthenticationFilter extends HttpFilter {

    private static final String ADMIN_ID_HEADER = "X-Admin-Id";
    private static final String ADMIN_NAME_HEADER = "X-Admin-Name";
    private static final String AUTHORIZATION_HEADER = "Authorization";
    private static final String BEARER_PREFIX = "Bearer ";
    private static final String ADMIN_PATH_PREFIX = "/api/admin/";
    private static final String PERMISSION_PATH_PREFIX = "/api/permission/";
    private static final String MESSAGE_HISTORY_PATH_PREFIX = "/api/c2c/message/";
    private static final String LOGIN_PATH = "/api/admin/auth/login";
    private static final String LOGOUT_PATH = "/api/admin/auth/logout";
    private static final Set<String> OPERATOR_READ_ONLY_POST_PATHS = Set.of(
            "/api/admin/user/page",
            "/api/admin/friend/page",
            "/api/admin/sensitive-word/detect",
            "/api/admin/sensitive-word/filter"
    );

    private final JwtUtil jwtUtil;
    private final AdminMapper adminMapper;
    private final AdminRoleMapper adminRoleMapper;

    public AdminAuthenticationFilter(
            JwtUtil jwtUtil,
            AdminMapper adminMapper,
            AdminRoleMapper adminRoleMapper) {
        this.jwtUtil = jwtUtil;
        this.adminMapper = adminMapper;
        this.adminRoleMapper = adminRoleMapper;
    }

    @Override
    protected void doFilter(
            HttpServletRequest request,
            HttpServletResponse response,
            FilterChain chain) throws IOException, ServletException {
        String path = requestPath(request);
        if (isPublicRequest(request.getMethod(), path) || !isProtectedPath(path)) {
            chain.doFilter(request, response);
            return;
        }

        Claims claims = verifiedClaims(request);
        if (claims == null) {
            response.sendError(HttpServletResponse.SC_UNAUTHORIZED, "Unauthorized");
            return;
        }

        String adminId = claims.get("adminId", String.class);
        if (adminId == null || adminId.isBlank()) {
            response.sendError(HttpServletResponse.SC_UNAUTHORIZED, "Unauthorized");
            return;
        }

        AdminDO admin = currentEnabledAdmin(adminId);
        if (admin == null) {
            response.sendError(HttpServletResponse.SC_UNAUTHORIZED, "Unauthorized");
            return;
        }

        String roleCode = currentEnabledRole(admin);
        if (!isKnownRole(roleCode) || !isAuthorized(roleCode, request.getMethod(), path)) {
            response.sendError(HttpServletResponse.SC_FORBIDDEN, "Forbidden");
            return;
        }

        chain.doFilter(new VerifiedAdminRequest(request, admin.getAdminId(), admin.getUsername()), response);
    }

    private Claims verifiedClaims(HttpServletRequest request) {
        String authorization = request.getHeader(AUTHORIZATION_HEADER);
        if (authorization == null || !authorization.startsWith(BEARER_PREFIX)) {
            return null;
        }
        String token = authorization.substring(BEARER_PREFIX.length()).trim();
        if (token.isEmpty()) {
            return null;
        }
        return jwtUtil.getClaimsFromToken(token);
    }

    private boolean isAuthorized(String roleCode, String method, String path) {
        if (!"OPERATOR".equals(roleCode)) {
            return true;
        }
        if (path.startsWith(PERMISSION_PATH_PREFIX)) {
            return false;
        }
        return isReadMethod(method)
                || LOGOUT_PATH.equals(path)
                || ("POST".equalsIgnoreCase(method) && OPERATOR_READ_ONLY_POST_PATHS.contains(path));
    }

    private AdminDO currentEnabledAdmin(String adminId) {
        AdminDO admin = adminMapper.selectOne(
                new LambdaQueryWrapper<AdminDO>().eq(AdminDO::getAdminId, adminId));
        return admin != null && Integer.valueOf(1).equals(admin.getStatus()) ? admin : null;
    }

    private String currentEnabledRole(AdminDO admin) {
        if (admin.getRoleId() == null) {
            return "";
        }
        AdminRoleDO role = adminRoleMapper.selectById(admin.getRoleId());
        if (role == null || !Integer.valueOf(1).equals(role.getStatus())) {
            return "";
        }
        return normalizedRole(role.getRoleCode());
    }

    private boolean isKnownRole(String roleCode) {
        return "SUPER_ADMIN".equals(roleCode)
                || "ADMIN".equals(roleCode)
                || "OPERATOR".equals(roleCode);
    }

    private boolean isReadMethod(String method) {
        return "GET".equalsIgnoreCase(method) || "HEAD".equalsIgnoreCase(method);
    }

    private boolean isPublicRequest(String method, String path) {
        return "OPTIONS".equalsIgnoreCase(method) || LOGIN_PATH.equals(path);
    }

    private boolean isProtectedPath(String path) {
        return path.startsWith(ADMIN_PATH_PREFIX)
                || path.startsWith(PERMISSION_PATH_PREFIX)
                || path.startsWith(MESSAGE_HISTORY_PATH_PREFIX);
    }

    private String requestPath(HttpServletRequest request) {
        String uri = request.getRequestURI();
        String contextPath = request.getContextPath();
        if (contextPath != null && !contextPath.isEmpty() && uri.startsWith(contextPath)) {
            return uri.substring(contextPath.length());
        }
        return uri;
    }

    private String normalizedRole(String roleCode) {
        return roleCode == null ? "" : roleCode.trim().toUpperCase(Locale.ROOT);
    }

    private static final class VerifiedAdminRequest extends HttpServletRequestWrapper {

        private final String adminId;
        private final String adminName;

        private VerifiedAdminRequest(HttpServletRequest request, String adminId, String adminName) {
            super(request);
            this.adminId = adminId;
            this.adminName = adminName;
        }

        @Override
        public String getHeader(String name) {
            if (ADMIN_ID_HEADER.equalsIgnoreCase(name)) {
                return adminId;
            }
            if (ADMIN_NAME_HEADER.equalsIgnoreCase(name)) {
                return adminName;
            }
            return super.getHeader(name);
        }

        @Override
        public Enumeration<String> getHeaders(String name) {
            if (ADMIN_ID_HEADER.equalsIgnoreCase(name)) {
                return Collections.enumeration(List.of(adminId));
            }
            if (ADMIN_NAME_HEADER.equalsIgnoreCase(name)) {
                return adminName == null
                        ? Collections.emptyEnumeration()
                        : Collections.enumeration(List.of(adminName));
            }
            return super.getHeaders(name);
        }

        @Override
        public Enumeration<String> getHeaderNames() {
            List<String> names = new ArrayList<>();
            Enumeration<String> original = super.getHeaderNames();
            boolean hasAdminId = false;
            boolean hasAdminName = false;
            while (original != null && original.hasMoreElements()) {
                String name = original.nextElement();
                names.add(name);
                hasAdminId = hasAdminId || ADMIN_ID_HEADER.equalsIgnoreCase(name);
                hasAdminName = hasAdminName || ADMIN_NAME_HEADER.equalsIgnoreCase(name);
            }
            if (!hasAdminId) {
                names.add(ADMIN_ID_HEADER);
            }
            if (!hasAdminName && adminName != null) {
                names.add(ADMIN_NAME_HEADER);
            }
            return Collections.enumeration(names);
        }
    }
}
