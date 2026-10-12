package com.xzll.auth.security;

import com.xzll.common.web.InternalAuthFilter;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.web.servlet.FilterRegistrationBean;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

import jakarta.servlet.Filter;
import java.util.function.Predicate;

/**
 * SEC-24 服务间内部鉴权——im-auth 过滤器注册（密钥校验先于 Spring Security 链）。
 * <p>
 * 豁免清单以 WebSecurityConfig permitAll + 源码实查"是否读取 X-User-Id 身份"逐一核对：
 * <ul>
 *   <li>豁免（公开入口，不读 X-User-Id，直连无身份伪造风险）：/oauth/token、/oauth/refresh、
 *       /oauth/validate（token 参数自证）、/user/register、/verify/code/**、/rsa/publicKey、
 *       /.well-known/jwks.json、/actuator/**、swagger 族</li>
 *   <li>不豁免：/api/device/**（permitAll 但读取 X-User-Id——SEC-24 原始复现面）、
 *       /oauth/logout、/oauth/batch-logout（读 X-User-Id）、/user/** 其他（既有 Basic 认证不变，
 *       密钥先行双保险）</li>
 * </ul>
 * 既有 Spring Security（Basic realm）行为零改动：本过滤器在其之前，仅做密钥门。
 */
@Configuration
public class InternalAuthFilterConfig {

    @Value("${CH09_INTERNAL_KEY:}")
    private String internalKey;

    @Bean
    public FilterRegistrationBean<Filter> internalAuthFilterRegistration() {
        FilterRegistrationBean<Filter> registration = new FilterRegistrationBean<>();
        registration.setFilter(new InternalAuthFilter(() -> internalKey, authExemptPredicate()));
        registration.addUrlPatterns("/*");
        registration.setOrder(Integer.MIN_VALUE); // SEC-24: 密钥先行（先于 Spring Security 链）
        registration.setName("internalAuthFilter");
        return registration;
    }

    static Predicate<String> authExemptPredicate() {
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
