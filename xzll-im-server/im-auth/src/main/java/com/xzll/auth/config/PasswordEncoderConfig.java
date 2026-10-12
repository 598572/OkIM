package com.xzll.auth.config;

import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

/**
 * 密码编码器配置。
 *
 * v70：新增压测专用 SHA-256 快速模式——nacos `im.auth.password-encoder=sha256` 时启用。
 * 背景：BCrypt(cost10) 单次校验 ~340ms 纯 CPU，十万连接压测的登录风暴被它钉死在 ~50 建连/s。
 * sha256 模式格式：{sha256:salt} + hex(sha256(salt + rawPassword))；verify 兼容
 * {sha256:...} 与裸 bcrypt($2a$...) 两种存量格式，生产环境不配置该键则维持 bcrypt 行为不变。
 */
@Slf4j
@Configuration
public class PasswordEncoderConfig {

    /** 压测快速模式的固定盐（仅限压测账号使用；生产不配置 password-encoder 键即走 bcrypt） */
    private static final String SHA256_SALT = "xzll-stress-2026";

    private static final String SHA256_PREFIX = "{sha256}";

    @Value("${im.auth.password-encoder:bcrypt}")
    private String passwordEncoderType;

    @Value("${im.auth.bcrypt-strength:10}")
    private int bcryptStrength;

    @Bean
    public PasswordEncoder passwordEncoder() {
        if ("sha256".equalsIgnoreCase(passwordEncoderType)) {
            log.warn("[PasswordEncoder] 启用压测快速 SHA-256 模式（仅限压测环境！生产必须使用 bcrypt）");
            return new PasswordEncoder() {
                private final BCryptPasswordEncoder bcryptDelegate = new BCryptPasswordEncoder();

                private String sha256Hex(String raw) {
                    try {
                        MessageDigest md = MessageDigest.getInstance("SHA-256");
                        byte[] dig = md.digest((SHA256_SALT + raw).getBytes(StandardCharsets.UTF_8));
                        StringBuilder sb = new StringBuilder(64);
                        for (byte b : dig) {
                            sb.append(String.format("%02x", b));
                        }
                        return sb.toString();
                    } catch (NoSuchAlgorithmException e) {
                        throw new IllegalStateException(e);
                    }
                }

                @Override
                public String encode(CharSequence rawPassword) {
                    return SHA256_PREFIX + sha256Hex(rawPassword.toString());
                }

                @Override
                public boolean matches(CharSequence rawPassword, String encodedPassword) {
                    if (encodedPassword != null && encodedPassword.startsWith(SHA256_PREFIX)) {
                        String expect = encodedPassword.substring(SHA256_PREFIX.length());
                        String actual = sha256Hex(rawPassword.toString());
                        return MessageDigest.isEqual(
                                expect.getBytes(StandardCharsets.UTF_8), actual.getBytes(StandardCharsets.UTF_8));
                    }
                    // 存量 bcrypt 哈希（未重铸的账号）仍按 bcrypt 校验
                    return bcryptDelegate.matches(rawPassword, encodedPassword);
                }
            };
        }
        return new BCryptPasswordEncoder(bcryptStrength);
    }
}
