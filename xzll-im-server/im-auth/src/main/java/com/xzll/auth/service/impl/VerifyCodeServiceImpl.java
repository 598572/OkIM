package com.xzll.auth.service.impl;

import cn.hutool.core.lang.Assert;
import com.xzll.auth.service.SmsService;
import com.xzll.auth.service.VerifyCodeService;
import com.xzll.common.constant.ImConstant.RedisKeyConstant;
import com.xzll.common.utils.RedissonUtils;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RAtomicLong;
import org.redisson.api.RedissonClient;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;

import java.time.Duration;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.util.concurrent.ThreadLocalRandom;
import java.util.concurrent.TimeUnit;

/**
 * 验证码服务实现
 */
@Slf4j
@Service
public class VerifyCodeServiceImpl implements VerifyCodeService {

    private static final int CODE_LENGTH = 6;
    private static final int CODE_TTL_MINUTES = 5;
    private static final int SEND_INTERVAL_SECONDS = 60;
    private static final int DAILY_LIMIT = 10;

    // SEC-27a: verify-code 校验尝试限制（CWE-307）——失败计数键前缀，与既有键空间无冲突（grep 已核）
    private static final String VERIFY_ATTEMPTS_KEY_PREFIX = "im:verify:attempts:";
    // SEC-27a: 失败达 5 次直接拒绝，直至计数 TTL（=验证码 TTL 5 分钟）过期
    private static final int VERIFY_ATTEMPT_LIMIT = 5;

    @Autowired
    private RedissonUtils redissonUtils;

    @Autowired
    private SmsService smsService;

    @Autowired
    private RedissonClient redissonClient;

    @Override
    public void sendCode(String phone) {
        Assert.notBlank(phone, "手机号不能为空");

        String limitKey = RedisKeyConstant.VERIFY_CODE_LIMIT_KEY + phone;
        String countKey = RedisKeyConstant.VERIFY_CODE_COUNT_KEY + phone;

        // 检查发送间隔（60秒内不能重复发送）
        if (redissonUtils.existsString(limitKey)) {
            throw new RuntimeException("发送过于频繁，请稍后再试");
        }

        // 检查每日发送次数
        String countStr = redissonUtils.getString(countKey);
        int count = countStr != null ? Integer.parseInt(countStr) : 0;
        if (count >= DAILY_LIMIT) {
            throw new RuntimeException("今日发送次数已达上限");
        }

        // 生成6位随机验证码
        String code = generateCode();

        // 发送短信
        boolean sent = smsService.sendVerificationCode(phone, code);
        if (!sent) {
            throw new RuntimeException("短信发送失败，请稍后再试");
        }

        // 存储验证码到Redis，5分钟过期
        String codeKey = RedisKeyConstant.VERIFY_CODE_KEY + phone;
        redissonUtils.setString(codeKey, code, CODE_TTL_MINUTES, TimeUnit.MINUTES);

        // 设置发送间隔限制
        redissonUtils.setString(limitKey, "1", SEND_INTERVAL_SECONDS, TimeUnit.SECONDS);

        // 更新每日发送次数，TTL到当天24点
        redissonUtils.setString(countKey, String.valueOf(count + 1));
        long secondsUntilMidnight = secondsUntilMidnight();
        redissonUtils.expire(countKey, secondsUntilMidnight, TimeUnit.SECONDS);

        log.info("验证码已发送，手机号: {}, 今日第{}次", phone, count + 1);
    }

    @Override
    public boolean validateCode(String phone, String code) {
        Assert.notBlank(phone, "手机号不能为空");
        Assert.notBlank(code, "验证码不能为空");

        // SEC-27a: 校验尝试限制——失败达 5 次直接拒绝，直至计数 TTL 过期
        RAtomicLong attempts = redissonClient.getAtomicLong(VERIFY_ATTEMPTS_KEY_PREFIX + phone);
        if (attempts.get() >= VERIFY_ATTEMPT_LIMIT) {
            throw new RuntimeException("尝试次数过多，请稍后再试");
        }

        String codeKey = RedisKeyConstant.VERIFY_CODE_KEY + phone;
        String storedCode = redissonUtils.getString(codeKey);

        if (storedCode == null) {
            throw new RuntimeException("验证码已过期，请重新获取");
        }

        if (!storedCode.equals(code)) {
            // SEC-27a: 校验失败计数；仅首次失败设 TTL=验证码 TTL（5 分钟），窗口不因继续失败延长
            if (attempts.incrementAndGet() == 1) {
                attempts.expire(CODE_TTL_MINUTES, TimeUnit.MINUTES);
            }
            throw new RuntimeException("验证码错误");
        }

        // 校验成功后删除，一次性使用
        redissonUtils.deleteString(codeKey);
        return true;
    }

    private String generateCode() {
        StringBuilder sb = new StringBuilder(CODE_LENGTH);
        ThreadLocalRandom random = ThreadLocalRandom.current();
        for (int i = 0; i < CODE_LENGTH; i++) {
            sb.append(random.nextInt(10));
        }
        return sb.toString();
    }

    private long secondsUntilMidnight() {
        LocalDateTime now = LocalDateTime.now();
        LocalDateTime midnight = now.toLocalDate().plusDays(1).atTime(LocalTime.MIDNIGHT);
        return Duration.between(now, midnight).getSeconds();
    }
}
