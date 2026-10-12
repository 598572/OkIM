package com.xzll.auth.domain;

import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * 压测数据入口的创建请求（pressure-test-data-api-v1）。
 * <p>
 * 刻意只含三个字段：username/password/phone——不存在 UID、角色、状态等字段，
 * 调用方结构上无法指定主键/角色/禁用状态（默认值全部来自服务端既有逻辑）。
 * 不含 verifyCode：专用入口不走验证码链路。
 * 空白/格式校验由 {@code UserServiceImpl.registerUser} 现有规则统一负责。
 */
@Data
@NoArgsConstructor
@AllArgsConstructor
public class TestUserCreateRequest {

    private String username;

    private String password;

    private String phone;
}
