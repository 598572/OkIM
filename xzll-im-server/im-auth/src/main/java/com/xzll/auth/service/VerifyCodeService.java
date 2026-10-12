package com.xzll.auth.service;

/**
 * 验证码服务
 */
public interface VerifyCodeService {

    /**
     * 生成并发送验证码
     *
     * @param phone 手机号
     */
    void sendCode(String phone);

    /**
     * 校验验证码（校验后删除，一次性使用）
     *
     * @param phone 手机号
     * @param code  验证码
     * @return 是否校验通过
     */
    boolean validateCode(String phone, String code);
}
