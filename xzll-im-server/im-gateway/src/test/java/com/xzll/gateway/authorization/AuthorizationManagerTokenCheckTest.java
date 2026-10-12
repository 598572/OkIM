package com.xzll.gateway.authorization;

import cn.hutool.crypto.digest.DigestUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.gateway.config.AuthConfig;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RedissonClient;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.jwt.Jwt;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

/**
 * 回归测试（ch08 v3 S6 离线补拉定位）：网关 token 校验必须走精确键 O(1) 读取。
 * <p>
 * 原实现用 {@code redissonClient.getKeys().getKeysByPattern(精确键)} —— Redisson 以小 chunk 逐游标遍历
 * 整个键空间，实测 25 万键下单次校验触发 1.2 万~26 万次 SCAN、耗时 1.2~11.5s，是网关侧 REST 请求
 * （含 /chat/c2c/history 离线补拉）延迟的主因。本测试把「不再扫描键空间」钉死。
 */
@ExtendWith(MockitoExtension.class)
class AuthorizationManagerTokenCheckTest {

    private static final long USER_ID = 151502584832L;
    private static final String TOKEN = "unit-test-token";

    @Mock
    private RedissonUtils redissonUtils;

    @Mock
    private RedissonClient redissonClient;

    @Mock
    private AuthConfig authConfig;

    @InjectMocks
    private AuthorizationManager authorizationManager;

    /** JWT 带设备类型（走精确键主路径） */
    private Jwt jwtWithDeviceType(int deviceTypeCode) {
        return Jwt.withTokenValue(TOKEN)
                .header("alg", "none")
                .claim("id", USER_ID)
                .claim("device_type", deviceTypeCode)
                .build();
    }

    /** JWT 不带设备类型（走兼容模式路径） */
    private Jwt jwtWithoutDeviceType() {
        return Jwt.withTokenValue(TOKEN)
                .header("alg", "none")
                .claim("id", USER_ID)
                .build();
    }

    private Authentication authenticationOf(Jwt jwt) {
        Authentication authentication = mock(Authentication.class);
        when(authentication.getPrincipal()).thenReturn(jwt);
        return authentication;
    }

    @Test
    void exactKeyHitReturnsTrueWithoutKeyspaceScan() {
        when(redissonUtils.getString(anyString())).thenReturn(String.valueOf(USER_ID));

        assertTrue(authorizationManager.checkTokenInRedis(authenticationOf(jwtWithDeviceType(1)), null));

        ArgumentCaptor<String> keyCaptor = ArgumentCaptor.forClass(String.class);
        verify(redissonUtils).getString(keyCaptor.capture());
        assertEquals("userLogin:token:" + USER_ID + ":1:" + DigestUtil.md5Hex(TOKEN),
                keyCaptor.getValue(), "必须按精确键读取（key 格式：USER_TOKEN_KEY+userId:deviceType:md5）");
        verifyNoInteractions(redissonClient);
    }

    @Test
    void exactKeyMissReturnsFalse() {
        when(redissonUtils.getString(anyString())).thenReturn(null);

        assertFalse(authorizationManager.checkTokenInRedis(authenticationOf(jwtWithDeviceType(1)), null));
        verifyNoInteractions(redissonClient);
    }

    /** 键存在但存的是别人的 userId —— 不能放行（防越权） */
    @Test
    void exactKeyWithMismatchedUserIdReturnsFalse() {
        when(redissonUtils.getString(anyString())).thenReturn("999");

        assertFalse(authorizationManager.checkTokenInRedis(authenticationOf(jwtWithDeviceType(1)), null));
        verifyNoInteractions(redissonClient);
    }

    @Test
    void compatibleModeHitsKnownDeviceTypeWithoutKeyspaceScan() {
        when(redissonUtils.getString(anyString())).thenReturn(String.valueOf(USER_ID));

        assertTrue(authorizationManager.checkTokenInRedisCompatibleMode(
                jwtWithoutDeviceType(), String.valueOf(USER_ID)));
        verifyNoInteractions(redissonClient);
    }

    @Test
    void compatibleModeMissReturnsFalseAfterCheckingAllDeviceTypes() {
        when(redissonUtils.getString(anyString())).thenReturn(null);

        assertFalse(authorizationManager.checkTokenInRedisCompatibleMode(
                jwtWithoutDeviceType(), String.valueOf(USER_ID)));

        // 设备类型是有限枚举（1/2/3/4），逐个精确键 GET 即可，最多 4 次，绝不遍历键空间
        ArgumentCaptor<String> keyCaptor = ArgumentCaptor.forClass(String.class);
        verify(redissonUtils, org.mockito.Mockito.times(4)).getString(keyCaptor.capture());
        for (int i = 0; i < keyCaptor.getAllValues().size(); i++) {
            assertEquals("userLogin:token:" + USER_ID + ":" + (i + 1) + ":" + DigestUtil.md5Hex(TOKEN),
                    keyCaptor.getAllValues().get(i));
        }
        verifyNoInteractions(redissonClient);
    }
}
