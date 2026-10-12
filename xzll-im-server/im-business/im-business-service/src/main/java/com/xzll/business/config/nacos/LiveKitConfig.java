package com.xzll.business.config.nacos;

import lombok.Getter;
import lombok.Setter;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.cloud.context.config.annotation.RefreshScope;
import org.springframework.stereotype.Component;

/**
 * LiveKit 音视频通话配置
 */
@Setter
@Getter
@Component
@RefreshScope
@ConfigurationProperties(prefix = "livekit")
public class LiveKitConfig {

    /**
     * LiveKit API Key
     */
    private String apiKey;

    /**
     * LiveKit API Secret
     */
    private String apiSecret;

    /**
     * LiveKit WebSocket URL
     */
    private String wsUrl;
}
