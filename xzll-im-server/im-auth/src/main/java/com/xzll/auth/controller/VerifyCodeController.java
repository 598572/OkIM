package com.xzll.auth.controller;

import com.xzll.auth.service.VerifyCodeService;
import com.xzll.common.pojo.base.WebBaseResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.web.bind.annotation.*;

import java.util.Map;

/**
 * 验证码控制器
 */
@RestController
@Slf4j
@RequestMapping("/verify/code")
public class VerifyCodeController {

    @Autowired
    private VerifyCodeService verifyCodeService;

    /**
     * 发送验证码
     */
    @PostMapping("/send")
    public WebBaseResponse<Boolean> sendCode(@RequestBody Map<String, String> params) {
        try {
            String phone = params.get("phone");
            verifyCodeService.sendCode(phone);
            return WebBaseResponse.returnResultSuccess(true);
        } catch (Exception e) {
            return WebBaseResponse.returnResultError("发送失败：" + e.getMessage());
        }
    }

    /**
     * 校验验证码（测试用）
     */
    @PostMapping("/check")
    public WebBaseResponse<Boolean> checkCode(@RequestBody Map<String, String> params) {
        try {
            String phone = params.get("phone");
            String code = params.get("code");
            boolean result = verifyCodeService.validateCode(phone, code);
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            return WebBaseResponse.returnResultError("校验失败：" + e.getMessage());
        }
    }
}
