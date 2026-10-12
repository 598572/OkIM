package com.xzll.common.config;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * ch08批A(P06)：gRPC 客户端参数配置化后的默认值守卫。
 * 默认值必须等于 2026-09-08 前的硬编码值（10MB/8KB/30s/5s），保证配置迁移零行为漂移。
 */
class GrpcClientConfigDefaultsTest {

    @Test
    void defaultsMustMatchFormerHardcodedValues() {
        GrpcClientConfig config = new GrpcClientConfig();

        assertEquals(10 * 1024 * 1024, config.getMaxInboundMessageSize(), "maxInboundMessageSize 默认须为原硬编码 10MB");
        assertEquals(8192, config.getMaxInboundMetadataSize(), "maxInboundMetadataSize 默认须为原硬编码 8KB");
        assertEquals(30, config.getKeepAliveTime(), "keepAliveTime 默认须为原硬编码 30s");
        assertEquals(5, config.getKeepAliveTimeout(), "keepAliveTimeout 默认须为原硬编码 5s");
    }
}
