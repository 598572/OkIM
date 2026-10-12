package com.xzll.business.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.xzll.business.config.nacos.AssistantAiConfig;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.function.Consumer;

/**
 * AI 服务（Python）HTTP 客户端：幂等提交、查状态、取消、订阅执行事件。
 *
 * 认证：x-internal-key（ch9 内部密钥）；Python 侧同样校验。
 * 事件订阅用 JDK HttpClient 的 ofInputStream 逐行读 SSE（开发方案 §5.2 订阅执行事件），
 * 每行回调给订阅方，不缓存整流。
 */
@Slf4j
@Service
public class AiServiceClient {

    private static final ObjectMapper MAPPER = new ObjectMapper();

    @Resource
    private AssistantAiConfig aiConfig;

    private final HttpClient httpClient = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(3))
            .build();

    /** AI 服务响应：HTTP 成功 + 业务可用。 */
    public static class AiResponse {
        public final int httpStatus;
        public final JsonNode body;

        public AiResponse(int httpStatus, JsonNode body) {
            this.httpStatus = httpStatus;
            this.body = body;
        }

        /** 202=新受理 200=已有作业（幂等复用） */
        public boolean accepted() {
            return httpStatus == 202 || httpStatus == 200;
        }

        public boolean conflict() {
            return httpStatus == 409;
        }
    }

    private HttpRequest.Builder base(String path) {
        HttpRequest.Builder b = HttpRequest.newBuilder()
                .uri(URI.create(aiConfig.getBaseUrl() + path))
                .timeout(Duration.ofMillis(aiConfig.getHttpTimeoutMs()))
                .header("Content-Type", "application/json");
        if (aiConfig.getInternalKey() != null && !aiConfig.getInternalKey().isBlank()) {
            b.header("x-internal-key", aiConfig.getInternalKey());
        }
        return b;
    }

    public AiResponse submitJob(String requestJson) throws Exception {
        HttpRequest req = base("/internal/v1/jobs")
                .POST(HttpRequest.BodyPublishers.ofString(requestJson, StandardCharsets.UTF_8))
                .build();
        HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString());
        return new AiResponse(resp.statusCode(), MAPPER.readTree(resp.body()));
    }

    /** 索引作业提交（B 批）：幂等，同 indexJobId 复用 */
    public AiResponse submitIndexJob(String requestJson) throws Exception {
        HttpRequest req = base("/internal/v1/index/jobs")
                .POST(HttpRequest.BodyPublishers.ofString(requestJson, StandardCharsets.UTF_8))
                .build();
        HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString());
        return new AiResponse(resp.statusCode(), resp.body().isEmpty()
                ? MAPPER.createObjectNode() : MAPPER.readTree(resp.body()));
    }

    public AiResponse jobStatus(String taskId) throws Exception {
        HttpRequest req = base("/internal/v1/jobs/" + taskId).GET().build();
        HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString());
        return new AiResponse(resp.statusCode(), resp.body().isEmpty()
                ? MAPPER.createObjectNode() : MAPPER.readTree(resp.body()));
    }

    public AiResponse cancelJob(String taskId) throws Exception {
        HttpRequest req = base("/internal/v1/jobs/" + taskId + "/cancel")
                .POST(HttpRequest.BodyPublishers.noBody()).build();
        HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString());
        return new AiResponse(resp.statusCode(), resp.body().isEmpty()
                ? MAPPER.createObjectNode() : MAPPER.readTree(resp.body()));
    }

    /**
     * 订阅作业执行事件（SSE）。onEvent 收到 (eventType, dataJson)；
     * 阻塞至流结束或线程中断，调用方放到独立线程执行。
     *
     * R5 钉死：Python 侧空闲期发 ": keepalive" 注释行保活，解析器 SHALL 忽略
     * 注释行（不产生事件、不打断后续事件解析）——读循环本身借此保持活跃。
     */
    public void streamEvents(String taskId, Consumer<String[]> onEvent) throws Exception {
        HttpRequest req = base("/internal/v1/jobs/" + taskId + "/events")
                .header("Accept", "text/event-stream")
                .GET()
                .build();
        HttpResponse<InputStream> resp =
                httpClient.send(req, HttpResponse.BodyHandlers.ofInputStream());
        if (resp.statusCode() != 200) {
            log.warn("AI事件订阅失败 taskId={} http={}", taskId, resp.statusCode());
            return;
        }
        SseLineParser parser = new SseLineParser();
        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(resp.body(), StandardCharsets.UTF_8))) {
            String line;
            while (!Thread.currentThread().isInterrupted() && (line = reader.readLine()) != null) {
                String[] event = parser.feed(line);
                if (event != null) {
                    onEvent.accept(event);
                }
            }
        }
    }

    /** SSE 行解析器（包级可见：单测钉 keepalive 行为）。 */
    static final class SseLineParser {
        private String eventType;
        private final StringBuilder data = new StringBuilder();

        /** 喂一行；构成完整事件返回 [eventType, data]，否则返回 null。 */
        String[] feed(String line) {
            if (line == null || line.isEmpty()) {
                String[] event = null;
                if (eventType != null && data.length() > 0) {
                    event = new String[]{eventType, data.toString()};
                }
                eventType = null;
                data.setLength(0);
                return event;
            }
            if (line.startsWith("event:")) {
                eventType = line.substring(6).trim();
            } else if (line.startsWith("data:")) {
                data.append(line.substring(5).trim());
            }
            // 注释行（: keepalive）忽略：不产生事件；readLine 因该行保持活跃
            return null;
        }
    }
}
