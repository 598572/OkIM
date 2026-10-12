package com.xzll.auth.service;

import com.xzll.auth.config.Oauth2Config;
import com.xzll.auth.constant.AuthConstant;
import com.xzll.auth.domain.SecurityUser;
import com.xzll.auth.util.DeviceTypeContext;
import com.xzll.common.constant.enums.ImTerminalType;
import com.nimbusds.jose.jwk.JWKSet;
import com.nimbusds.jose.jwk.RSAKey;
import com.nimbusds.jose.jwk.source.ImmutableJWKSet;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.oauth2.jwt.JwtDecoder;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.NimbusJwtDecoder;
import org.springframework.security.oauth2.jwt.NimbusJwtEncoder;
import org.springframework.test.util.ReflectionTestUtils;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.NoSuchAlgorithmException;
import java.security.interfaces.RSAPublicKey;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * SEC-22 JwtTokenService 空 authorities 兜底单测：ROLE_ADMIN → ROLE_USER。
 * 真实 JWT 编解码（RSA keypair + Nimbus encoder/decoder），断言 authorities claim 实际内容。
 */
class JwtTokenServiceFallbackRoleTest {

    private JwtTokenService service;
    private JwtDecoder jwtDecoder;

    @BeforeEach
    void setUp() throws NoSuchAlgorithmException {
        KeyPairGenerator gen = KeyPairGenerator.getInstance("RSA");
        gen.initialize(2048);
        KeyPair pair = gen.genKeyPair();
        RSAPublicKey pub = (RSAPublicKey) pair.getPublic();

        JwtEncoder encoder = new NimbusJwtEncoder(
                new ImmutableJWKSet<>(new JWKSet(new RSAKey.Builder(pub).privateKey(pair.getPrivate()).build())));
        jwtDecoder = NimbusJwtDecoder.withPublicKey(pub).build();

        service = new JwtTokenService(encoder, jwtDecoder, oauth2ConfigWithTimeout(1800));
    }

    private Oauth2Config oauth2ConfigWithTimeout(int seconds) {
        Oauth2Config config = mock(Oauth2Config.class);
        when(config.getTokenTimeOut()).thenReturn(seconds);
        return config;
    }

    @AfterEach
    void tearDown() {
        DeviceTypeContext.clear();
        RequestContextHolder.resetRequestAttributes();
    }

    private SecurityUser userWithoutAuthorities() {
        SecurityUser user = new SecurityUser();
        user.setId(111L);
        user.setUsername("regular");
        user.setPassword("x");
        user.setEnabled(true);
        user.setAuthorities(null); // 空 authorities → 触发兜底分支
        return user;
    }

    /** 空 authorities 兜底=USER（无前缀，不再是 ROLE_ADMIN）——真实 sign/parse 全链断言 */
    @Test
    void sec22_fallbackAuthorityIsRoleUser() {
        MockHttpServletRequest request = new MockHttpServletRequest();
        RequestContextHolder.setRequestAttributes(new ServletRequestAttributes(request));
        DeviceTypeContext.setDeviceType(ImTerminalType.ANDROID);

        String token = service.generateAccessToken(userWithoutAuthorities(), ImTerminalType.ANDROID);

        Jwt jwt = jwtDecoder.decode(token);
        List<String> authorities = jwt.getClaimAsStringList("authorities");
        assertEquals(1, authorities.size());
        assertEquals("USER", authorities.get(0));
        assertTrue(authorities.stream().noneMatch("ADMIN"::equals));
        assertTrue(authorities.stream().noneMatch(a -> a.startsWith("ROLE_")), "禁止双重前缀");
    }
}
