package com.xzll.auth.config;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * 压测数据准备入口（/internal/test-data/users）配置。
 * <p>
 * 密钥经环境变量注入（PRESSURE_TEST_KEY），仓库不落字面值；
 * 默认 enabled=false —— 入口默认关闭（pressure-test-data-api-v1：fail-closed）。
 * 典型启用配置（Nacos imAuth.yaml 或环境）：
 * <pre>
 * pressure-test:
 *   enabled: true
 *   key: ${PRESSURE_TEST_KEY:}
 * </pre>
 */
@Data
@ConfigurationProperties(prefix = "pressure-test")
public class PressureTestProperties {

    /** 是否启用测试数据入口；默认 false。 */
    private boolean enabled = false;

    /** 专用密钥；必须经环境注入非空值，空值视为未启用。 */
    private String key = "";
}
