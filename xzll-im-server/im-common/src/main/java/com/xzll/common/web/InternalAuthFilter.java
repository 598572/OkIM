package com.xzll.common.web;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Predicate;
import java.util.function.Supplier;

/**
 * SEC-24 服务间内部鉴权过滤器（CWE-284/290）。
 * <p>
 * 服务原本无条件信任网关注入的 X-User-Id 头——直连服务端口伪造头即可冒充任意用户
 * （round 4 实测 131:18082 /api/device/list 双值差分）。本过滤器要求所有请求携带
 * 网关注入的 {@code x-internal-key} 共享密钥：缺失/不匹配 → 401（常量时间比较防时序探测）。
 * <p>
 * 语义边界：密钥保护的是"只有网关能注入身份头"——拿到密钥+伪造 X-User-Id 等价于模拟网关
 * 行为（这正是设计目标：密钥不可得则伪造不可达）。
 * <p>
 * 未配置密钥（keySupplier 返回空）→ fail-open 放行 + 启动期一次性 WARN：
 * 保护未生效时行为与历史现状一致（不比现状更坏）；部署环境经 compose fail-fast 强制提供密钥。
 * <p>
 * 豁免清单由各服务注册时传入（auth 的公开端点：登录/注册/验证码/密钥分发/actuator/swagger；
 * business/social 无公开端点=不豁免）。auth 特例：/api/device/** 虽 permitAll 但读取
 * X-User-Id 身份——不豁免（正是 SEC-24 原始复现面）。
 */
@Slf4j
public class InternalAuthFilter extends OncePerRequestFilter {

    /** SEC-24: 内部共享密钥请求头（网关 InternalKeyGlobalFilter 注入） */
    public static final String INTERNAL_KEY_HEADER = "x-internal-key";

    private static final AtomicBoolean UNCONFIGURED_WARNED = new AtomicBoolean(false);

    private final Supplier<String> keySupplier;
    private final Predicate<String> exemptPredicate;

    public InternalAuthFilter(Supplier<String> keySupplier, Predicate<String> exemptPredicate) {
        this.keySupplier = keySupplier;
        this.exemptPredicate = exemptPredicate;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        String expected = keySupplier.get();
        if (expected == null || expected.isEmpty()) {
            if (UNCONFIGURED_WARNED.compareAndSet(false, true)) {
                log.warn("SEC-24: 内部密钥未配置（CH09_INTERNAL_KEY），X-User-Id 伪造保护未生效——请配置后重启");
            }
            filterChain.doFilter(request, response);
            return;
        }

        String uri = request.getRequestURI();
        if (exemptPredicate != null && exemptPredicate.test(uri)) {
            filterChain.doFilter(request, response);
            return;
        }

        String presented = request.getHeader(INTERNAL_KEY_HEADER);
        if (presented == null || !constantTimeEquals(expected, presented)) {
            log.warn("【SEC-24】直连请求缺失/不匹配内部密钥被拒 - uri: {}, remote: {}",
                    uri, request.getRemoteAddr());
            response.sendError(HttpServletResponse.SC_UNAUTHORIZED);
            return;
        }
        filterChain.doFilter(request, response);
    }

    /** 常量时间比较（防时序侧信道） */
    private static boolean constantTimeEquals(String a, String b) {
        return MessageDigest.isEqual(
                a.getBytes(StandardCharsets.UTF_8), b.getBytes(StandardCharsets.UTF_8));
    }
}
