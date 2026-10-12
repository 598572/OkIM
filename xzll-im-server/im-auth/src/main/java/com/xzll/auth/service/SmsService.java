package com.xzll.auth.service;

/**
 * 短信发送服务
 */
public interface SmsService {

    /**
     * 发送短信验证码
     *
     * @param phone 手机号
     * @param code  验证码
     * @return 是否发送成功
     */
    boolean sendVerificationCode(String phone, String code);
}
