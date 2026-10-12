package com.xzll.gateway.filter;

import org.junit.jupiter.api.Test;
import org.springframework.http.MediaType;
import org.springframework.mock.http.server.reactive.MockServerHttpRequest;
import org.springframework.mock.web.server.MockServerWebExchange;
import org.springframework.web.server.WebFilterChain;
import reactor.core.publisher.Mono;

import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 回归测试（第12章 CH12-A）：SSE 请求必须绕过响应整包聚合。
 *
 * 背景：ResponseLogRecordFilter 用 buffer() 把整个响应攒齐再转发，SSE 的逐事件
 * 到达会被压平到流结束，流式输出失去意义。客户端 Accept 声明 text/event-stream
 * 时，过滤器必须原样放行（不再装饰响应体）。
 */
class ResponseLogRecordFilterSseBypassTest {

    private final ResponseLogRecordFilter filter = new ResponseLogRecordFilter();

    @Test
    void eventStreamRequestShouldBypassDecoration() {
        MockServerHttpRequest request = MockServerHttpRequest
                .get("http://localhost/im-business/api/assistant/task/123/events")
                .accept(MediaType.TEXT_EVENT_STREAM)
                .build();
        MockServerWebExchange exchange = MockServerWebExchange.from(request);
        AtomicReference<Object> responseSeen = new AtomicReference<>();
        WebFilterChain chain = e -> {
            responseSeen.set(e.getResponse());
            return Mono.empty();
        };

        filter.filter(exchange, chain).block();

        // 原样放行：chain 里看到的响应就是原始响应（未被装饰）
        assertTrue(responseSeen.get() == exchange.getResponse(),
                "SSE 请求不得装饰响应体（应原样透传）");
    }

    @Test
    void normalJsonRequestShouldStillDecorate() {
        MockServerHttpRequest request = MockServerHttpRequest
                .post("http://localhost/im-business/api/assistant/task")
                .contentType(MediaType.APPLICATION_JSON)
                .body("{}");
        MockServerWebExchange exchange = MockServerWebExchange.from(request);
        AtomicReference<Object> responseSeen = new AtomicReference<>();
        WebFilterChain chain = e -> {
            responseSeen.set(e.getResponse());
            return Mono.empty();
        };

        filter.filter(exchange, chain).block();

        assertFalse(responseSeen.get() == exchange.getResponse(),
                "普通 JSON 请求仍走响应日志装饰");
    }
}
