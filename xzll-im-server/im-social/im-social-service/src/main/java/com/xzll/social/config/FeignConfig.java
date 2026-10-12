package com.xzll.social.config;

import feign.RequestInterceptor;
import jakarta.servlet.http.HttpServletRequest;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

/**
 * Feign 配置：跨服务调用透传用户身份 + SEC-24 内部密钥。
 *
 * 网关（AuthGlobalFilter）解析 JWT 后把 userId 写入 X-User-Id 请求头，
 * im-business 的 UserContextUtils 优先读该头识别当前用户（防 IDOR）。
 * 该拦截器对 im-social 内所有 Feign client 全局生效。
 *
 * 走查12项#1（P0 朋友圈只见自己）实锤：SEC-24（2026-09-26 上线）后
 * im-business 的 InternalAuthFilter 拦 /* 要求 x-internal-key，本拦截器
 * 只透传 X-User-Id → POST /api/friend/list 全部 401 → FriendQueryService
 * fail-closed 返回空好友集 → 朋友圈 feed 只剩本人帖子。修复：服务间调用
 * 补带共享密钥（语义与网关 InternalKeyGlobalFilter 注入行为对齐）。
 */
@Slf4j
@Configuration
public class FeignConfig {

    /** SEC-24: 内部共享密钥（与 im-business InternalAuthFilter 同源环境变量） */
    @Value("${CH09_INTERNAL_KEY:}")
    private String internalKey;

    @Bean
    public RequestInterceptor userContextRequestInterceptor() {
        return template -> {
            if (StringUtils.isNotBlank(internalKey)) {
                template.header(com.xzll.common.web.InternalAuthFilter.INTERNAL_KEY_HEADER, internalKey);
            } else {
                // 与 InternalAuthFilter 的 fail-open 语义对齐：密钥未配置时不带头发送
                log.warn("SEC-24: CH09_INTERNAL_KEY 未配置，Feign 调用不带内部密钥（下游将 401 拒绝）");
            }
            ServletRequestAttributes attributes =
                    (ServletRequestAttributes) RequestContextHolder.getRequestAttributes();
            if (attributes == null) {
                return;
            }
            HttpServletRequest request = attributes.getRequest();
            String userId = request.getHeader("X-User-Id");
            if (StringUtils.isNotBlank(userId)) {
                template.header("X-User-Id", userId);
            } else {
                log.warn("Feign 调用缺少 X-User-Id 请求头，im-business 将无法识别当前用户");
            }
        };
    }
}
