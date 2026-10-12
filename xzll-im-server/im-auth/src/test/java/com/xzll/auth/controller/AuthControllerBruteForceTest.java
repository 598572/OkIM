package com.xzll.auth.controller;

import com.xzll.auth.config.Oauth2Config;
import com.xzll.auth.domain.SecurityUser;
import com.xzll.auth.mapper.ImUserMapper;
import com.xzll.auth.service.JwtTokenService;
import com.xzll.auth.service.TokenStoreHelper;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.redisson.api.RAtomicLong;
import org.redisson.api.RLock;
import org.redisson.api.RedissonClient;
import org.springframework.security.authentication.AuthenticationManager;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-27b /oauth/token 登录尝试限制（CWE-307）单测。
 * <p>
 * 风格对齐 UserControllerResetByPhoneTest：无 Spring 上下文，纯 Mockito，不依赖真实 Redis。
 */
class AuthControllerBruteForceTest {

    private AuthController controller;
    private AuthenticationManager authenticationManager;
    private JwtTokenService jwtTokenService;
    private UserDetailsService userDetailsService;
    private RedissonUtils redissonUtils;
    private RedissonClient redissonClient;
    private Oauth2Config oauth2Config;
    private TokenStoreHelper tokenStoreHelper;
    private ImUserMapper imUserMapper;
    private PasswordEncoder passwordEncoder;
    private RAtomicLong failCounter;

    @BeforeEach
    void setUp() {
        controller = new AuthController();
        authenticationManager = mock(AuthenticationManager.class);
        jwtTokenService = mock(JwtTokenService.class);
        userDetailsService = mock(UserDetailsService.class);
        redissonUtils = mock(RedissonUtils.class);
        redissonClient = mock(RedissonClient.class);
        oauth2Config = mock(Oauth2Config.class);
        tokenStoreHelper = mock(TokenStoreHelper.class);
        imUserMapper = mock(ImUserMapper.class);
        passwordEncoder = mock(PasswordEncoder.class);
        failCounter = mock(RAtomicLong.class);
        when(redissonClient.getAtomicLong(anyString())).thenReturn(failCounter);
        when(imUserMapper.exists(any())).thenReturn(true);

        ReflectionTestUtils.setField(controller, "authenticationManager", authenticationManager);
        ReflectionTestUtils.setField(controller, "jwtTokenService", jwtTokenService);
        ReflectionTestUtils.setField(controller, "userDetailsService", userDetailsService);
        ReflectionTestUtils.setField(controller, "redissonUtils", redissonUtils);
        ReflectionTestUtils.setField(controller, "redissonClient", redissonClient);
        ReflectionTestUtils.setField(controller, "oauth2Config", oauth2Config);
        ReflectionTestUtils.setField(controller, "tokenStoreHelper", tokenStoreHelper);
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

    /** 10 次失败后（计数≥10），后续登录直接拒绝且不进入认证流程 */
    @Test
    void sec27b_loginRejectedAfterTenFailures() {
        when(failCounter.get()).thenReturn(10L);

        WebBaseResponse<?> resp = controller.postAccessToken(loginParams("userA", "wrongPass"));

        assertEquals(-200, resp.getCode());
        assertEquals("尝试过于频繁，请稍后再试", resp.getMsg());
        verify(authenticationManager, never()).authenticate(any());
    }

    /** 9 次失败（未达上限）不误伤：仍正常进入认证并按原逻辑返回 */
    @Test
    void sec27b_belowLimitNotThrottled() {
        when(failCounter.get()).thenReturn(9L);
        when(authenticationManager.authenticate(any())).thenThrow(new BadCredentialsException("bad creds"));

        WebBaseResponse<?> resp = controller.postAccessToken(loginParams("userA", "wrongPass"));

        assertEquals(-200, resp.getCode());
        assertEquals("用户名或密码错误", resp.getMsg());
    }

    /** 认证失败计数 +1，首次失败设 TTL=15 分钟；既有文案"用户名或密码错误"逐字保持 */
    @Test
    void sec27b_failedLoginIncrementsCounterAndKeepsOriginalMessage() {
        when(failCounter.get()).thenReturn(0L);
        when(authenticationManager.authenticate(any())).thenThrow(new BadCredentialsException("bad creds"));
        when(failCounter.incrementAndGet()).thenReturn(1L);

        WebBaseResponse<?> resp = controller.postAccessToken(loginParams("userA", "wrongPass"));

        assertEquals(-200, resp.getCode());
        assertEquals("用户名或密码错误", resp.getMsg());
        verify(failCounter).incrementAndGet();
        verify(failCounter).expire(15, TimeUnit.MINUTES);
    }

    /** 第二次失败只累加计数，不重设 TTL */
    @Test
    void sec27b_secondFailureDoesNotResetTtl() {
        when(failCounter.get()).thenReturn(1L);
        when(authenticationManager.authenticate(any())).thenThrow(new BadCredentialsException("bad creds"));
        when(failCounter.incrementAndGet()).thenReturn(2L);

        controller.postAccessToken(loginParams("userA", "wrongPass"));

        verify(failCounter, never()).expire(anyLong(), any(TimeUnit.class));
    }

    /** 登录成功清除失败计数 */
    @Test
    void sec27b_successfulLoginClearsCounter() {
        stubSuccessfulAuth();

        WebBaseResponse<?> resp = controller.postAccessToken(loginParams("userA", "rightPass"));

        assertEquals(1, resp.getCode());
        verify(failCounter).delete();
    }

    /** 不同用户计数键独立 */
    @Test
    void sec27b_differentUsersUseIndependentCounters() {
        when(failCounter.get()).thenReturn(0L);
        when(authenticationManager.authenticate(any())).thenThrow(new BadCredentialsException("bad creds"));

        controller.postAccessToken(loginParams("userA", "wrongPass"));
        controller.postAccessToken(loginParams("userB", "wrongPass"));

        verify(redissonClient).getAtomicLong("im:login:fail:userA");
        verify(redissonClient).getAtomicLong("im:login:fail:userB");
    }

    private void stubSuccessfulAuth() {
        SecurityUser secUser = new SecurityUser();
        secUser.setId(123L);
        Authentication auth = mock(Authentication.class);
        when(auth.getPrincipal()).thenReturn(secUser);
        when(authenticationManager.authenticate(any())).thenReturn(auth);
        when(jwtTokenService.generateAccessToken(eq(secUser), any())).thenReturn("access-token");
        when(jwtTokenService.generateRefreshToken(eq(secUser), any())).thenReturn("refresh-token");
        when(oauth2Config.getTokenTimeOut()).thenReturn(1800);
        RLock lock = mock(RLock.class);
        try {
            when(lock.tryLock(anyLong(), anyLong(), any(TimeUnit.class))).thenReturn(true);
        } catch (InterruptedException e) {
            throw new IllegalStateException(e);
        }
        when(redissonClient.getLock(anyString())).thenReturn(lock);
        when(tokenStoreHelper.listTokenKeys(anyString(), anyInt())).thenReturn(Collections.emptyList());
    }
}
