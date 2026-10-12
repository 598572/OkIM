package com.xzll.auth.controller;

import com.xzll.auth.config.Oauth2Config;
import com.xzll.auth.mapper.ImUserMapper;
import com.xzll.auth.service.JwtTokenService;
import com.xzll.auth.service.TokenStoreHelper;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.redisson.api.RAtomicLong;
import org.redisson.api.RedissonClient;
import org.springframework.security.authentication.AuthenticationManager;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.HashMap;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-25 登录时序侧信道修复（CWE-208/204）单测：
 * 用户不存在分支对预生成 dummy BCrypt hash 执行等价校验，消除 ~120ms 时序差。
 * <p>
 * 风格对齐 UserControllerResetByPhoneTest：无 Spring 上下文，纯 Mockito。
 */
class AuthControllerTimingTest {

    private AuthController controller;
    private AuthenticationManager authenticationManager;
    private ImUserMapper imUserMapper;
    private PasswordEncoder passwordEncoder;
    private RAtomicLong failCounter;
    private RedissonClient redissonClient;

    @BeforeEach
    void setUp() {
        controller = new AuthController();
        authenticationManager = mock(AuthenticationManager.class);
        imUserMapper = mock(ImUserMapper.class);
        passwordEncoder = mock(PasswordEncoder.class);
        redissonClient = mock(RedissonClient.class);
        failCounter = mock(RAtomicLong.class);
        when(redissonClient.getAtomicLong(anyString())).thenReturn(failCounter);
        when(failCounter.get()).thenReturn(0L);

        ReflectionTestUtils.setField(controller, "authenticationManager", authenticationManager);
        ReflectionTestUtils.setField(controller, "jwtTokenService", mock(JwtTokenService.class));
        ReflectionTestUtils.setField(controller, "userDetailsService", mock(UserDetailsService.class));
        ReflectionTestUtils.setField(controller, "redissonUtils", mock(RedissonUtils.class));
        ReflectionTestUtils.setField(controller, "redissonClient", redissonClient);
        ReflectionTestUtils.setField(controller, "oauth2Config", mock(Oauth2Config.class));
        ReflectionTestUtils.setField(controller, "tokenStoreHelper", mock(TokenStoreHelper.class));
        ReflectionTestUtils.setField(controller, "imUserMapper", imUserMapper);
        ReflectionTestUtils.setField(controller, "passwordEncoder", passwordEncoder);
    }

    private Map<String, String> loginParams(String username, String password) {
        Map<String, String> params = new HashMap<>();
        params.put("username", username);
        params.put("password", password);
        params.put("device_type", "1");
        return params;
    }

    /** 用户不存在：执行等价 dummy BCrypt 校验后返回与错口令完全一致的文案，且不进入认证流程 */
    @Test
    void sec25_nonexistentUserPerformsEquivalentBcryptCheck() {
        when(imUserMapper.exists(any())).thenReturn(false);

        WebBaseResponse<?> resp = controller.postAccessToken(loginParams("ghostUser", "somePass"));

        assertEquals(-200, resp.getCode());
        assertEquals("用户名或密码错误", resp.getMsg());
        verify(passwordEncoder).matches(eq("somePass"), eq(AuthController.SEC25_DUMMY_BCRYPT_HASH));
        verify(authenticationManager, never()).authenticate(any());
    }

    /** 用户存在：走原认证路径，不做 dummy 校验，错口令文案逐字一致 */
    @Test
    void sec25_existingUserGoesThroughNormalAuthOnly() {
        when(imUserMapper.exists(any())).thenReturn(true);
        when(authenticationManager.authenticate(any())).thenThrow(new BadCredentialsException("bad creds"));

        WebBaseResponse<?> resp = controller.postAccessToken(loginParams("realUser", "wrongPass"));

        assertEquals(-200, resp.getCode());
        assertEquals("用户名或密码错误", resp.getMsg());
        verify(passwordEncoder, never()).matches(anyString(), anyString());
        verify(authenticationManager).authenticate(any());
    }

    /** 两条失败路径（用户不存在 / 口令错误）响应文案逐字一致——枚举信号消除 */
    @Test
    void sec25_nonexistentUserMessageIdenticalToWrongPasswordMessage() {
        when(imUserMapper.exists(any())).thenReturn(false);
        WebBaseResponse<?> ghost = controller.postAccessToken(loginParams("ghostUser", "x"));

        when(imUserMapper.exists(any())).thenReturn(true);
        when(authenticationManager.authenticate(any())).thenThrow(new BadCredentialsException("bad creds"));
        WebBaseResponse<?> real = controller.postAccessToken(loginParams("realUser", "wrongPass"));

        assertEquals(real.getMsg(), ghost.getMsg());
    }

    /** dummy hash 必须是合法 BCrypt(cost) 哈希：真实 BCryptPasswordEncoder 校验不抛异常且不匹配任意口令 */
    @Test
    void sec25_dummyHashIsValidBcryptConstant() {
        BCryptPasswordEncoder realEncoder = new BCryptPasswordEncoder();

        assertFalse(realEncoder.matches("anyPassword123", AuthController.SEC25_DUMMY_BCRYPT_HASH));
        assertFalse(realEncoder.matches("", AuthController.SEC25_DUMMY_BCRYPT_HASH));
    }

    /** 存在性查询异常（如 DB 故障）与原逻辑一致走外层兜底 catch，异常不以原始形态逃逸 */
    @Test
    void sec25_existsQueryFailureFallsIntoGenericErrorPath() {
        when(imUserMapper.exists(any())).thenThrow(new RuntimeException("db down"));

        WebBaseResponse<?> result = controller.postAccessToken(loginParams("userA", "pass"));

        assertEquals(-200, result.getCode());
    }
}
