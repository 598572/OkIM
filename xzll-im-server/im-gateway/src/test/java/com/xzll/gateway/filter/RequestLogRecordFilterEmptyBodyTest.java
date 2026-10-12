package com.xzll.gateway.filter;

import org.junit.jupiter.api.Test;
import org.springframework.http.MediaType;
import org.springframework.mock.http.server.reactive.MockServerHttpRequest;
import org.springframework.mock.web.server.MockServerWebExchange;
import org.springframework.web.server.WebFilterChain;
import reactor.core.publisher.Mono;

import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 回归测试：POST + Content-Type: application/json + 空 body 时，
 * RequestLogRecordFilter 必须继续向下游传递，而不是直接返回 200 空响应。
 */
class RequestLogRecordFilterEmptyBodyTest {

    private final RequestLogRecordFilter filter = new RequestLogRecordFilter();

    @Test
    void emptyJsonPostShouldContinueChain() {
        MockServerHttpRequest request = MockServerHttpRequest
                .post("http://localhost/im-business/api/chat/group/history?chatId=100-2-1&pageSize=50")
                .contentType(MediaType.APPLICATION_JSON)
                .build();
        MockServerWebExchange exchange = MockServerWebExchange.from(request);
        boolean[] called = {false};
        WebFilterChain chain = e -> {
            called[0] = true;
            return Mono.empty();
        };

        filter.filter(exchange, chain).block();

        assertTrue(called[0], "空 body 的 JSON POST 必须继续走下游过滤链");
    }

    @Test
    void jsonPostWithBodyStillContinuesChain() {
        MockServerHttpRequest request = MockServerHttpRequest
                .post("http://localhost/api/chat/c2c/history")
                .contentType(MediaType.APPLICATION_JSON)
                .body("{}");
        MockServerWebExchange exchange = MockServerWebExchange.from(request);
        boolean[] called = {false};
        WebFilterChain chain = e -> {
            called[0] = true;
            return Mono.empty();
        };

        filter.filter(exchange, chain).block();

        assertTrue(called[0], "带 body 的 JSON POST 必须继续走下游过滤链");
    }
}
