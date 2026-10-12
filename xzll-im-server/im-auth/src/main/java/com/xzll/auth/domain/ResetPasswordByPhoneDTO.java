package com.xzll.auth.domain;

import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * 忘记密码——通过手机号+短信验证码重置密码入参（ch7 账号管理）
 */
@Data
@AllArgsConstructor
@NoArgsConstructor
public class ResetPasswordByPhoneDTO {

    /** 手机号 */
    private String phone;

    /** 短信验证码 */
    private String verifyCode;

    /** 新密码（至少8位，包含字母和数字） */
    private String newPassword;
}
