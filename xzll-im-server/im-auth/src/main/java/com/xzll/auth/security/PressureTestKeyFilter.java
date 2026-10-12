package com.xzll.auth.security;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.context.SecurityContext;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.util.List;

/**
 * 压测数据入口密钥过滤器（pressure-test-data-api-v1）。
 * <p>
 * 仅精确拦截 {@code POST /internal/test-data/users}：
 * 禁用 → 404（业务执行前拒绝，对外不暴露路径存在性）；
 * 密钥缺失/错误 → 401；
 * 校验通过 → 注入一次性 ROLE_PRESSURE_TEST Authentication，
 * 使 {@code anyRequest().authenticated()} 放行到控制器（控制器内仍有第二道 gate 校验）。
 * 其余路径直通，原有认证语义零改动（不 permitAll 新路径）。
 */
@Slf4j
public class PressureTestKeyFilter extends OncePerRequestFilter {

    static final String PROTECTED_PATH = "/internal/test-data/users";
    static final String KEY_HEADER = "X-Pressure-Test-Key";
    private static final String ROLE = "ROLE_PRESSURE_TEST";

    private final PressureTestGate gate;

    public PressureTestKeyFilter(PressureTestGate gate) {
        this.gate = gate;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        if (!PROTECTED_PATH.equals(request.getServletPath())
                && !PROTECTED_PATH.equals(request.getRequestURI())) {
            filterChain.doFilter(request, response);
            return;
        }
        if (!gate.isEnabled()) {
            log.info("压测数据入口请求被拒绝：入口未启用");
            response.sendError(gate.disabledStatus());
            return;
        }
        String presented = request.getHeader(KEY_HEADER);
        if (!gate.keyMatches(presented)) {
            log.info("压测数据入口请求被拒绝：密钥缺失或不匹配");
            response.sendError(gate.unauthorizedStatus());
            return;
        }
        SecurityContext context = SecurityContextHolder.createEmptyContext();
        context.setAuthentication(new UsernamePasswordAuthenticationToken(
                "pressure-test-entry", null, List.of(new SimpleGrantedAuthority(ROLE))));
        SecurityContextHolder.setContext(context);
        try {
            filterChain.doFilter(request, response);
        } finally {
            SecurityContextHolder.clearContext();
        }
    }
}
