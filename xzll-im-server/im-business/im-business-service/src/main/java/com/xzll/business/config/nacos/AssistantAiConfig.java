package com.xzll.business.config.nacos;

import jakarta.annotation.PostConstruct;
import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.stereotype.Component;

/**
 * AI 服务接入配置（Nacos 可覆盖，环境变量兜底本地开发）。
 *
 * 密钥约定（开发方案 §5.2）：
 * - internalKey 与 ch9 的 CH09_INTERNAL_KEY 同值，走 x-internal-key 头；
 * - serviceToken 是 AI 服务专用密钥（x-ai-service-token），网关不注入——
 *   用于区分“AI 服务直连”与“用户经网关”两条通路，防止用户伪造内部取数/回调。
 * 未配置时 fail-open（与 InternalAuthFilter 未配置行为一致），生产必须配置。
 * 注意：@ConfigurationProperties 的代码默认值不解析 ${} 占位符，密钥兜底走环境变量。
 */
@Data
@Component
@ConfigurationProperties(prefix = "assistant.ai")
public class AssistantAiConfig {

    /** AI 服务基地址（Python FastAPI） */
    private String baseUrl = "http://127.0.0.1:8600";

    /** ch9 内部密钥（x-internal-key）；Nacos 未配置时读环境变量 CH09_INTERNAL_KEY */
    private String internalKey;

    /** AI 服务专用密钥（x-ai-service-token）；Nacos 未配置时读环境变量 AI_SERVICE_TOKEN */
    private String serviceToken;

    /** 提交/取消 HTTP 超时（毫秒） */
    private long httpTimeoutMs = 5000;

    /** 派发补偿：重扫间隔（毫秒） */
    private long dispatchRescanMs = 10000;

    /** 派发退避基数（毫秒） */
    private long dispatchBackoffMs = 15000;

    /** 派发最大尝试次数（超过标 FAILED，不再投递） */
    private int dispatchMaxAttempts = 10;

    /** 总结范围消息上限（超出明确报错，不静默截断） */
    private int summaryMaxMessages = 500;

    /** 机器人用户ID（D 批：真实用户行，不可正常登录；由部署环境注册并配置） */
    private String botUserId;

    @PostConstruct
    void resolveEnvDefaults() {
        if (internalKey == null || internalKey.isBlank()) {
            internalKey = System.getenv("CH09_INTERNAL_KEY");
        }
        if (serviceToken == null || serviceToken.isBlank()) {
            serviceToken = System.getenv("AI_SERVICE_TOKEN");
        }
    }
}
