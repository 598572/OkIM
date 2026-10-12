package com.xzll.business.config.nacos;

import lombok.Getter;
import lombok.Setter;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.cloud.context.config.annotation.RefreshScope;
import org.springframework.stereotype.Component;

/**
 * MobPush 推送配置
 */
@Setter
@Getter
@Component
@RefreshScope
@ConfigurationProperties(prefix = "mobpush")
public class MobPushConfig {

    /**
     * 是否启用 MobPush
     */
    private boolean enabled = false;

    /**
     * MobPush AppKey
     */
    private String appKey;

    /**
     * MobPush AppSecret
     */
    private String appSecret;

    /**
     * 是否生产环境（iOS）
     */
    private boolean production = false;
}
