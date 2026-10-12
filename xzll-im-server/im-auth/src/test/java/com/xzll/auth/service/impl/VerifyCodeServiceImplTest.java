package com.xzll.auth.service.impl;

import com.xzll.auth.service.SmsService;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.redisson.api.RAtomicLong;
import org.redisson.api.RedissonClient;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-27a verify-code 校验尝试限制（CWE-307）单测。
 * <p>
 * 风格对齐 UserControllerResetByPhoneTest：无 Spring 上下文，纯 Mockito，不依赖真实 Redis。
 */
class VerifyCodeServiceImplTest {

    private static final String PHONE_A = "13800138000";
    private static final String PHONE_B = "13900139000";
    private static final String ATTEMPTS_KEY_A = "im:verify:attempts:" + PHONE_A;

    private VerifyCodeServiceImpl service;
    private RedissonUtils redissonUtils;
    private SmsService smsService;
    private RedissonClient redissonClient;
    private RAtomicLong attemptsCounter;

    @BeforeEach
    void setUp() {
        service = new VerifyCodeServiceImpl();
        redissonUtils = mock(RedissonUtils.class);
        smsService = mock(SmsService.class);
        redissonClient = mock(RedissonClient.class);
        attemptsCounter = mock(RAtomicLong.class);
        when(redissonClient.getAtomicLong(anyString())).thenReturn(attemptsCounter);
        ReflectionTestUtils.setField(service, "redissonUtils", redissonUtils);
        ReflectionTestUtils.setField(service, "smsService", smsService);
        ReflectionTestUtils.setField(service, "redissonClient", redissonClient);
    }

    /** 5 次失败后（计数=5），后续校验直接拒绝，且不再读取验证码 */
    @Test
    void sec27a_attemptLimitRejectsAfterFiveFailures() {
        when(attemptsCounter.get()).thenReturn(5L);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.validateCode(PHONE_A, "000000"));

        assertEquals("尝试次数过多，请稍后再试", ex.getMessage());
        verify(redissonUtils, never()).getString(anyString());
    }

    /** 4 次失败（未达上限）时仍正常进入校验流程 */
    @Test
    void sec27a_belowLimitStillEntersValidation() {
        when(attemptsCounter.get()).thenReturn(4L);
        when(redissonUtils.getString("verify:code:" + PHONE_A)).thenReturn("123456");

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.validateCode(PHONE_A, "000000"));

        assertEquals("验证码错误", ex.getMessage());
    }

    /** 校验失败计数 +1，首次失败（计数达 1）设 TTL=验证码 TTL 5 分钟 */
    @Test
    void sec27a_failedAttemptIncrementsCounterAndSetsTtlOnce() {
        when(attemptsCounter.get()).thenReturn(0L);
        when(redissonUtils.getString("verify:code:" + PHONE_A)).thenReturn("123456");
        when(attemptsCounter.incrementAndGet()).thenReturn(1L);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.validateCode(PHONE_A, "000000"));

        assertEquals("验证码错误", ex.getMessage());
        verify(attemptsCounter).incrementAndGet();
        verify(attemptsCounter).expire(5, TimeUnit.MINUTES);
    }

    /** 第二次失败只累加计数，不重设 TTL（窗口不因继续失败而延长） */
    @Test
    void sec27a_secondFailureDoesNotResetTtl() {
        when(attemptsCounter.get()).thenReturn(1L);
        when(redissonUtils.getString("verify:code:" + PHONE_A)).thenReturn("123456");
        when(attemptsCounter.incrementAndGet()).thenReturn(2L);

        assertThrows(RuntimeException.class, () -> service.validateCode(PHONE_A, "000000"));

        verify(attemptsCounter).incrementAndGet();
        verify(attemptsCounter, never()).expire(org.mockito.ArgumentMatchers.anyLong(),
                org.mockito.ArgumentMatchers.any(TimeUnit.class));
    }

    /** 不同手机号计数键独立 */
    @Test
    void sec27a_differentPhonesUseIndependentCounters() {
        when(attemptsCounter.get()).thenReturn(0L);
        when(redissonUtils.getString(anyString())).thenReturn("123456");
        when(attemptsCounter.incrementAndGet()).thenReturn(1L);

        assertThrows(RuntimeException.class, () -> service.validateCode(PHONE_A, "000000"));
        assertThrows(RuntimeException.class, () -> service.validateCode(PHONE_B, "000000"));

        verify(redissonClient).getAtomicLong("im:verify:attempts:" + PHONE_A);
        verify(redissonClient).getAtomicLong("im:verify:attempts:" + PHONE_B);
    }

    /** 验证码已过期（无 codeKey）不计入尝试次数：无爆破面，防对任意手机号零成本灌满计数 */
    @Test
    void sec27a_expiredCodeDoesNotCountAsAttempt() {
        when(attemptsCounter.get()).thenReturn(0L);
        when(redissonUtils.getString("verify:code:" + PHONE_A)).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.validateCode(PHONE_A, "000000"));

        assertEquals("验证码已过期，请重新获取", ex.getMessage());
        verify(attemptsCounter, never()).incrementAndGet();
    }

    /** 原有正常路径回归守卫：正确验证码通过且一次性删除，不计入尝试 */
    @Test
    void sec27a_correctCodeStillPassesAndIsNotCounted() {
        when(attemptsCounter.get()).thenReturn(2L);
        when(redissonUtils.getString("verify:code:" + PHONE_A)).thenReturn("123456");

        assertTrue(service.validateCode(PHONE_A, "123456"));

        verify(redissonUtils).deleteString("verify:code:" + PHONE_A);
        verify(attemptsCounter, never()).incrementAndGet();
        verify(attemptsCounter, never()).expire(org.mockito.ArgumentMatchers.anyLong(),
                org.mockito.ArgumentMatchers.any(TimeUnit.class));
    }

    /** 发送路径（sendCode）不受本次修改影响的回归守卫 */
    @Test
    void sec27a_sendCodePathStillWorks() {
        when(redissonUtils.existsString("verify:code:limit:" + PHONE_A)).thenReturn(false);
        when(redissonUtils.getString("verify:code:count:" + PHONE_A)).thenReturn(null);
        when(smsService.sendVerificationCode(eq(PHONE_A), anyString())).thenReturn(true);

        service.sendCode(PHONE_A);

        verify(redissonUtils).setString(eq("verify:code:" + PHONE_A), anyString(),
                eq(5L), eq(TimeUnit.MINUTES));
    }
}
