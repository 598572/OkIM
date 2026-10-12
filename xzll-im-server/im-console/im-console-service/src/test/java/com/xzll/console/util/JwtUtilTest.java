package com.xzll.console.util;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * JwtUtil 单测：密钥无默认值 + 启动强度校验 + 签发/验签基本行为
 */
class JwtUtilTest {

    private static final String VALID_SECRET = "test-only-jwt-secret-key-for-console-unit-tests";

    @Test
    void missingSecretFailsFast() {
        assertThrows(IllegalStateException.class, () -> new JwtUtil(null, 60_000L));
    }

    @Test
    void blankSecretFailsFast() {
        assertThrows(IllegalStateException.class, () -> new JwtUtil("   ", 60_000L));
    }

    @Test
    void weakSecretFailsFast() {
        // 12 字节 < HS256 要求的 32 字节
        IllegalStateException ex = assertThrows(
                IllegalStateException.class,
                () -> new JwtUtil("short-secret", 60_000L));
        assertTrue(ex.getMessage().contains("jwt.secret"));
    }

    @Test
    void boundarySecretOf32BytesIsAccepted() {
        // 恰好 32 字节（256 位）应可启动
        JwtUtil jwtUtil = new JwtUtil("0123456789abcdef0123456789abcdef", 60_000L);
        String token = jwtUtil.generateToken("A1", "admin", "ADMIN");
        assertTrue(jwtUtil.validateToken(token));
    }

    @Test
    void generateAndParseRoundTripKeepsClaims() {
        JwtUtil jwtUtil = new JwtUtil(VALID_SECRET, 60_000L);

        String token = jwtUtil.generateToken("ADMIN001", "admin", "SUPER_ADMIN");

        assertTrue(jwtUtil.validateToken(token));
        assertEquals("ADMIN001", jwtUtil.getAdminIdFromToken(token));
        assertEquals("admin", jwtUtil.getUsernameFromToken(token));
        assertEquals("SUPER_ADMIN", jwtUtil.getRoleCodeFromToken(token));
        assertNotNull(jwtUtil.getExpirationDateFromToken(token));
    }

    @Test
    void expiredTokenIsInvalid() {
        JwtUtil jwtUtil = new JwtUtil(VALID_SECRET, -1_000L);

        String token = jwtUtil.generateToken("ADMIN001", "admin", "ADMIN");

        assertFalse(jwtUtil.validateToken(token));
    }

    @Test
    void tokenSignedWithDifferentSecretIsRejected() {
        JwtUtil signer = new JwtUtil(VALID_SECRET, 60_000L);
        JwtUtil verifier = new JwtUtil(VALID_SECRET + "-another", 60_000L);

        String token = signer.generateToken("ADMIN001", "admin", "ADMIN");

        assertNull(verifier.getClaimsFromToken(token));
        assertFalse(verifier.validateToken(token));
    }
}
