package com.xzll.common.config;

import org.apache.commons.pool2.impl.GenericObjectPoolConfig;
import org.junit.jupiter.api.Test;
import org.springframework.data.redis.connection.lettuce.LettucePoolingClientConfiguration;

import java.time.Duration;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * ch08批A(P06)：Lettuce 池/超时配置真实装配回归守卫。
 * 此前 @Value 字段读入但工厂未消费（裸 LettuceConnectionFactory），timeout/池参数全部失效。
 */
class RedisConfigWiringTest {

    @Test
    void clientConfigurationMustCarryCommandTimeoutAndPool() {
        RedisConfig config = new RedisConfig();
        config.setTimeout(12345);
        config.setMaxActive(30);
        config.setMaxIdle(20);
        config.setMinIdle(5);

        LettucePoolingClientConfiguration clientConfig = config.buildClientConfiguration();

        assertEquals(Duration.ofMillis(12345), clientConfig.getCommandTimeout(),
                "命令超时必须来自 spring.data.redis.timeout 配置");
        assertNotNull(clientConfig.getPoolConfig(), "池配置必须装配（commons-pool2 已引入）");

        GenericObjectPoolConfig<?> pool = clientConfig.getPoolConfig();
        assertEquals(30, pool.getMaxTotal());
        assertEquals(20, pool.getMaxIdle());
        assertEquals(5, pool.getMinIdle());
        // 借用等待必须有上限（避免池耗尽时无限阻塞）
        assertTrue(pool.getMaxWaitDuration().toMillis() > 0 && pool.getMaxWaitDuration().toMillis() <= 12345,
                "池借用等待须有界且不超过命令超时");
    }
}
