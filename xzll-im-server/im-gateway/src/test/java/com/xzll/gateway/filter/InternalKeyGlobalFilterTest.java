package com.xzll.gateway.filter;

import com.xzll.gateway.filter.InternalKeyGlobalFilter.InternalAuthHeader;
import org.junit.jupiter.api.Test;
import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.mock.http.server.reactive.MockServerHttpRequest;
import org.springframework.mock.web.server.MockServerWebExchange;
import reactor.core.publisher.Mono;

import java.lang.reflect.Field;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * SEC-24 网关侧密钥注入断言：经网关的请求必须携带 x-internal-key（与下游
 * InternalAuthFilter 配对——全链路契约测试的网关半边）。
 */
class InternalKeyGlobalFilterTest {

    private InternalKeyGlobalFilter filterWithKey(String key) throws Exception {
        InternalKeyGlobalFilter filter = new InternalKeyGlobalFilter();
        Field f = InternalKeyGlobalFilter.class.getDeclaredField("internalKey");
        f.setAccessible(true);
        f.set(filter, key);
        return filter;
    }

    /** 配置密钥 → 每个下游请求注入 x-internal-key（全链路契约：网关半边） */
    @Test
    void sec24_gatewayInjectsInternalKey() throws Exception {
        InternalKeyGlobalFilter filter = filterWithKey("shared-secret-abc");

        MockServerWebExchange exchange = MockServerWebExchange.from(
                MockServerHttpRequest.get("http://localhost/im-business/api/c2c/msg/datasource").build());

        GatewayFilterChain chain = mock(GatewayFilterChain.class);
        when(chain.filter(any())).thenReturn(Mono.empty());
        filter.filter(exchange, chain).block();

        assertEquals("shared-secret-abc",
                exchange.getRequest().getHeaders().getFirst(InternalAuthHeader.INTERNAL_KEY_HEADER));
    }

    /** 未配置 → 不注入（下游 fail-open 语义对齐） */
    @Test
    void sec24_gatewayUnconfiguredNotInjecting() throws Exception {
        InternalKeyGlobalFilter filter = filterWithKey("");

        MockServerWebExchange exchange = MockServerWebExchange.from(
                MockServerHttpRequest.get("http://localhost/im-business/api/c2c/msg/datasource").build());

        GatewayFilterChain chain = mock(GatewayFilterChain.class);
        when(chain.filter(any())).thenReturn(Mono.empty());
        filter.filter(exchange, chain).block();

        assertNull(exchange.getRequest().getHeaders().getFirst(InternalAuthHeader.INTERNAL_KEY_HEADER));
    }

    /** 头名契约：与下游 InternalAuthFilter.INTERNAL_KEY_HEADER 一致 */
    @Test
    void sec24_headerNameContract() throws Exception {
        assertEquals(com.xzll.common.web.InternalAuthFilter.INTERNAL_KEY_HEADER,
                InternalAuthHeader.INTERNAL_KEY_HEADER);
    }
}
