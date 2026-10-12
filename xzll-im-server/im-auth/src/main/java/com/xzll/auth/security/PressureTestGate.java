package com.xzll.auth.security;

import com.xzll.auth.config.PressureTestProperties;
import lombok.extern.slf4j.Slf4j;
import org.springframework.core.env.Environment;
import org.springframework.stereotype.Component;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Set;

/**
 * 压测数据入口启用门控（pressure-test-data-api-v1）。
 * <p>
 * 启用需三条件同时成立（fail-closed）：
 * ① 活动 profile 显式包含 {@code pressure-test}；
 * ② {@code pressure-test.enabled=true}；
 * ③ 专用密钥非空。
 * 任一活动 profile 含 {@code prod}/{@code production} 一票否决。
 * 任何异常按禁用处理。
 */
@Slf4j
@Component
public class PressureTestGate {

    /** 测试命名空间：仅允许 ch08_ 前缀用户名经此入口创建。 */
    public static final String USERNAME_NAMESPACE = "ch08_";

    static final String REQUIRED_PROFILE = "pressure-test";
    static final Set<String> FORBIDDEN_PROFILES = Set.of("prod", "production");

    private final Environment environment;
    private final PressureTestProperties properties;

    public PressureTestGate(Environment environment, PressureTestProperties properties) {
        this.environment = environment;
        this.properties = properties;
    }

    /** 是否启用（禁用原因记 debug 日志，不泄漏配置细节）。 */
    public boolean isEnabled() {
        try {
            Set<String> profiles = Set.of(environment.getActiveProfiles());
            if (!profiles.contains(REQUIRED_PROFILE)) {
                log.debug("压测数据入口禁用：缺少 {} profile", REQUIRED_PROFILE);
                return false;
            }
            for (String forbidden : FORBIDDEN_PROFILES) {
                if (profiles.contains(forbidden)) {
                    log.warn("压测数据入口禁用：检测到生产 profile {}", forbidden);
                    return false;
                }
            }
            if (!properties.isEnabled()) {
                log.debug("压测数据入口禁用：pressure-test.enabled 未开启");
                return false;
            }
            if (properties.getKey() == null || properties.getKey().isBlank()) {
                log.debug("压测数据入口禁用：专用密钥为空");
                return false;
            }
            return true;
        } catch (Exception e) {
            log.warn("压测数据入口门控异常，按禁用处理");
            return false;
        }
    }

    /** 禁用时的拒绝状态码：404（对外不暴露该路径存在）。 */
    public int disabledStatus() {
        return 404;
    }

    /** 密钥错误状态码。 */
    public int unauthorizedStatus() {
        return 401;
    }

    /**
     * 常量时间密钥比较（防时序侧信道）；空值/异常一律不匹配。
     */
    public boolean keyMatches(String presented) {
        if (presented == null || presented.isEmpty()) {
            return false;
        }
        byte[] expected = properties.getKey().getBytes(StandardCharsets.UTF_8);
        byte[] actual = presented.getBytes(StandardCharsets.UTF_8);
        return MessageDigest.isEqual(expected, actual);
    }

    /** 测试命名空间校验：username 必须以 ch08_ 开头（格式细节仍由 registerUser 校验）。 */
    public boolean inTestNamespace(String username) {
        return username != null && username.startsWith(USERNAME_NAMESPACE);
    }
}
