package com.xzll.auth.domain;

import lombok.Data;

/**
 * SEC-16: 修改密码请求体（CWE-598）。
 * 旧实现 oldPassword/newPassword 走 URL query（网关/Nginx access log、代理与 APM 全量落盘），
 * 迁移为 JSON body；服务端 body 优先、query 兜底（过渡期兼容旧客户端）。
 */
@Data
public class ChangePasswordRequest {

    private String userId;

    private String oldPassword;

    private String newPassword;
}
