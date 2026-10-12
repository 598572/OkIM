package com.xzll.auth.security;

import com.xzll.auth.config.PressureTestProperties;
import org.junit.jupiter.api.Test;
import org.springframework.mock.env.MockEnvironment;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 压测数据入口门控单测（pressure-test-data-api-v1）。
 * 纯 JUnit + MockEnvironment，无 Spring 上下文、无外部依赖。
 */
class PressureTestGateTest {

    private static final String KEY = "test-key-value-123";

    private PressureTestGate gate(MockEnvironment env, boolean enabled, String key) {
        PressureTestProperties props = new PressureTestProperties();
        props.setEnabled(enabled);
        props.setKey(key);
        return new PressureTestGate(env, props);
    }

    private MockEnvironment env(String... profiles) {
        MockEnvironment e = new MockEnvironment();
        if (profiles.length > 0) {
            e.setActiveProfiles(profiles);
        }
        return e;
    }

    // 默认（无 profile、无配置）必须禁用
    void defaultOff(MockEnvironment e) {
        assertFalse(gate(e, false, "").isEnabled());
        assertFalse(gate(e, false, KEY).isEnabled());
        assertFalse(gate(e, true, KEY).isEnabled());
    }

    @Test
    void disabledByDefaultWithoutProfile() {
        defaultOff(env());
    }

    @Test
    void enabledRequiresAllThreeConditions() {
        // 缺 profile：即使 enabled+key 也不开
        assertFalse(gate(env(), true, KEY).isEnabled());
        // profile 有、enabled 开、key 空：不开
        assertFalse(gate(env("pressure-test"), true, "").isEnabled());
        assertFalse(gate(env("pressure-test"), true, "   ").isEnabled());
        // 三条件齐：开
        assertTrue(gate(env("pressure-test"), true, KEY).isEnabled());
        // 多 profile 时包含 pressure-test 即可
        assertTrue(gate(env("dev", "pressure-test"), true, KEY).isEnabled());
    }

    @Test
    void productionProfileVetoesEnablement() {
        assertFalse(gate(env("pressure-test", "prod"), true, KEY).isEnabled());
        assertFalse(gate(env("pressure-test", "production"), true, KEY).isEnabled());
        // 生产 profile 即使未显式启用配置也不开
        assertFalse(gate(env("prod"), true, KEY).isEnabled());
    }

    @Test
    void gateExceptionFailsClosed() {
        MockEnvironment broken = new MockEnvironment() {
            @Override
            public String[] getActiveProfiles() {
                throw new IllegalStateException("boom");
            }
        };
        assertFalse(gate(broken, true, KEY).isEnabled());
    }

    @Test
    void keyComparison() {
        PressureTestGate g = gate(env("pressure-test"), true, KEY);
        assertTrue(g.keyMatches(KEY));
        assertFalse(g.keyMatches(KEY + "x"));
        assertFalse(g.keyMatches("wrong"));
        assertFalse(g.keyMatches(null));
        assertFalse(g.keyMatches(""));
    }

    @Test
    void statusCodes() {
        PressureTestGate g = gate(env("pressure-test"), true, KEY);
        assertEquals(404, g.disabledStatus());
        assertEquals(401, g.unauthorizedStatus());
    }

    @Test
    void namespaceGuard() {
        PressureTestGate g = gate(env("pressure-test"), true, KEY);
        assertTrue(g.inTestNamespace("ch08_s001"));
        assertFalse(g.inTestNamespace("zz_s001"));
        assertFalse(g.inTestNamespace("ch08"));
        assertFalse(g.inTestNamespace(null));
    }
}
