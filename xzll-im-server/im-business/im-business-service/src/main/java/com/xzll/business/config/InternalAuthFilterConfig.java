package com.xzll.business.config;

import com.xzll.common.web.InternalAuthFilter;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.web.servlet.FilterRegistrationBean;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

import jakarta.servlet.Filter;

/**
 * SEC-24 服务间内部鉴权——im-business 过滤器注册。
 * business 无公开端点（全部请求经网关），不设豁免；密钥缺失/不匹配一律 401。
 */
@Configuration
public class InternalAuthFilterConfig {

    @Value("${CH09_INTERNAL_KEY:}")
    private String internalKey;

    @Bean
    public FilterRegistrationBean<Filter> internalAuthFilterRegistration() {
        FilterRegistrationBean<Filter> registration = new FilterRegistrationBean<>();
        registration.setFilter(new InternalAuthFilter(() -> internalKey, uri -> false));
        registration.addUrlPatterns("/*");
        registration.setOrder(Integer.MIN_VALUE); // SEC-24: 密钥校验先于一切既有过滤/鉴权链
        registration.setName("internalAuthFilter");
        return registration;
    }
}
