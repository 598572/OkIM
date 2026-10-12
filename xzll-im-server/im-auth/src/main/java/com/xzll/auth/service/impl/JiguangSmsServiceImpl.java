package com.xzll.auth.service.impl;

import com.xzll.auth.service.SmsService;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.*;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestTemplate;

import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.HashMap;
import java.util.Map;

/**
 * 极光短信服务实现（REST API方式）
 * 文档: https://docs.jiguang.cn/jsms/server/rest_api_summary
 */
@Slf4j
@Service
public class JiguangSmsServiceImpl implements SmsService {

    private static final String API_URL = "https://api.sms.jpush.cn/v1/messages";

    @Value("${jiguang.sms.app-key:}")
    private String appKey;

    @Value("${jiguang.sms.master-secret:}")
    private String masterSecret;

    @Value("${jiguang.sms.enabled:false}")
    private boolean enabled;

    @Value("${jiguang.sms.template-id:1}")
    private int templateId;

    private final RestTemplate restTemplate = new RestTemplate();

    @Override
    public boolean sendVerificationCode(String phone, String code) {
        if (!enabled) {
            log.info("【短信发送-开发模式】手机号: {}, 验证码: {}", phone, code);
            return true;
        }

        try {
            String auth = Base64.getEncoder().encodeToString(
                    (appKey + ":" + masterSecret).getBytes(StandardCharsets.UTF_8));

            HttpHeaders headers = new HttpHeaders();
            headers.setContentType(MediaType.APPLICATION_JSON);
            headers.set("Authorization", "Basic " + auth);

            Map<String, Object> tempPara = new HashMap<>();
            tempPara.put("code", code);

            Map<String, Object> body = new HashMap<>();
            body.put("mobile", phone);
            body.put("temp_id", templateId);
            body.put("temp_para", tempPara);

            HttpEntity<Map<String, Object>> request = new HttpEntity<>(body, headers);
            ResponseEntity<String> response = restTemplate.exchange(API_URL, HttpMethod.POST, request, String.class);

            if (response.getStatusCode().is2xxSuccessful()) {
                log.info("短信验证码发送成功，手机号: {}, response: {}", phone, response.getBody());
                return true;
            } else {
                log.error("短信发送失败，手机号: {}, status: {}, response: {}",
                        phone, response.getStatusCode(), response.getBody());
                return false;
            }
        } catch (Exception e) {
            log.error("短信发送异常，手机号: {}", phone, e);
            return false;
        }
    }
}
