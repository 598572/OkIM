package com.xzll.gateway.filter;

import cn.hutool.core.util.StrUtil;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.cloud.gateway.filter.GlobalFilter;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.http.server.reactive.ServerHttpRequest;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

import java.util.concurrent.atomic.AtomicBoolean;

/**
 * SEC-24 服务间内部鉴权——网关侧密钥注入器。
 * <p>
 * 对所有经网关的下游请求注入 {@code x-internal-key} 共享密钥，下游服务
 * （business/social/auth，im-common InternalAuthFilter）校验该密钥后才会信任
 * X-User-Id 身份头——密钥保护"只有网关能注入身份头"，直连伪造不可达。
 * <p>
 * 未配置（CH09_INTERNAL_KEY 缺失）→ 不注入 + 一次性 WARN（下游 fail-open，行为同现状）；
 * 部署环境经 compose/.env.ch09 fail-fast 强制提供。
 */
@Component
@Order(5)
@Slf4j
public class InternalKeyGlobalFilter implements GlobalFilter, Ordered {

    /** SEC-24: 下游校验的共享密钥（与 InternalAuthFilter.INTERNAL_KEY_HEADER 配对） */
    @Value("${CH09_INTERNAL_KEY:}")
    private String internalKey;

    private final AtomicBoolean unconfiguredWarned = new AtomicBoolean(false);

    @Override
    public Mono<Void> filter(ServerWebExchange exchange, GatewayFilterChain chain) {
        if (StrUtil.isNotEmpty(internalKey)) {
            ServerHttpRequest mutated = exchange.getRequest().mutate()
                    .header(InternalAuthHeader.INTERNAL_KEY_HEADER, internalKey)
                    .build();
            return chain.filter(exchange.mutate().request(mutated).build());
        }
        if (unconfiguredWarned.compareAndSet(false, true)) {
            log.warn("SEC-24: 网关内部密钥未配置（CH09_INTERNAL_KEY），不注入 x-internal-key——下游保护未生效");
        }
        return chain.filter(exchange);
    }

    @Override
    public int getOrder() {
        return 5;
    }

    /** 头名常量（避免 gateway 依赖 im-common 的 servlet 类） */
    public static final class InternalAuthHeader {
        public static final String INTERNAL_KEY_HEADER = "x-internal-key";

        private InternalAuthHeader() {
        }
    }
}
