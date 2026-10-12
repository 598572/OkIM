package com.xzll.connect.util;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * SEC-05 日志 token 脱敏工具单测（CWE-532）：
 * 日志中完整 JWT 泄露修复——maskToken 保留前 8 字符 + "***"，空/超短全打码。
 * <p>
 * 风格对齐 C2CFastJsonRoundTripTest：纯 JUnit，无 Spring 上下文。
 */
class TokenUtilsMaskTokenTest {

    // SEC-05 测试样本：非 JWT 形态的合成串（避免 gitleaks 误报），maskToken 对任意串形态一视同仁
    private static final String SAMPLE_TOKEN =
            "sample-token-payload.signature-part-value-123456";

    /** 正常长度 token：保留前 8 字符 + *** ，且不泄露剩余部分 */
    @Test
    void sec05_maskTokenKeepsPrefixOnly() {
        String masked = TokenUtils.maskToken(SAMPLE_TOKEN);

        assertEquals(SAMPLE_TOKEN.substring(0, 8) + "***", masked);
        assertFalse(masked.contains("user_name"));
        assertFalse(masked.contains("sig-part"));
    }

    /** 超短 token（≤8 字符）全打码，防低位泄露还原 */
    @Test
    void sec05_maskTokenMasksShortTokenEntirely() {
        assertEquals("***", TokenUtils.maskToken("abc"));
        assertEquals("***", TokenUtils.maskToken("12345678"));
    }

    /** null 输出 "null" 字面（日志可读），空串全打码 */
    @Test
    void sec05_maskTokenHandlesNullAndEmpty() {
        assertEquals("null", TokenUtils.maskToken(null));
        assertEquals("***", TokenUtils.maskToken(""));
    }

    /** 打码结果不含任何 JWT 结构特征（. 分隔的 payload），防日志正则再泄露 */
    @Test
    void sec05_maskedOutputContainsNoJwtStructure() {
        String masked = TokenUtils.maskToken(SAMPLE_TOKEN);

        assertTrue(masked.endsWith("***"));
        assertFalse(masked.contains("."));
    }
}
