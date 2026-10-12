package com.xzll.console.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.console.entity.AdminDO;
import com.xzll.console.entity.AdminRoleDO;
import com.xzll.console.mapper.AdminMapper;
import com.xzll.console.mapper.AdminRoleMapper;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Map;

/**
 * E5：助手管理查询服务——角色矩阵 + Python 内部查询客户端。
 *
 * 角色矩阵（计划 §4 E5.5，所有接口独立执行同一矩阵）：
 * - OPERATOR：只读运行概览（overview），无任务/评测/跳转入口；
 * - ADMIN / SUPER_ADMIN：读脱敏任务、轨迹与评测；
 * - 教学内容展开（本轮未提供端点）仅 SUPER_ADMIN 且服务端开关启用。
 *
 * 降级语义：Python 不可用/超时 → 返回「暂不可用」结构（available=false），
 * 不得当作零任务/零错误/空轨迹成功返回。
 */
@Slf4j
@Service
public class AssistantAdminService {

    public static final String ROLE_OPERATOR = "OPERATOR";
    public static final String ROLE_ADMIN = "ADMIN";
    public static final String ROLE_SUPER_ADMIN = "SUPER_ADMIN";

    @Autowired
    private AdminMapper adminMapper;

    @Autowired
    private AdminRoleMapper adminRoleMapper;

    @Value("${assistant.python-base-url:http://127.0.0.1:8600}")
    private String pythonBaseUrl;

    /** 测试用：直接注入 mapper（standalone MockMvc 不起 Spring 上下文）。 */
    public AssistantAdminService(AdminMapper adminMapper, AdminRoleMapper adminRoleMapper) {
        this.adminMapper = adminMapper;
        this.adminRoleMapper = adminRoleMapper;
    }

    public AssistantAdminService() {
    }

    @Value("${assistant.admin-query-key:}")
    private String adminQueryKey;

    private final HttpClient httpClient = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(2)).build();

    /** 解析登录管理员的平台角色（跟随 AdminAuthenticationFilter 的角色归一）。 */
    public String resolveRole(String adminId) {
        if (adminId == null || adminId.isEmpty()) {
            return "";
        }
        AdminDO admin = adminMapper.selectOne(
                new LambdaQueryWrapper<AdminDO>().eq(AdminDO::getAdminId, adminId));
        if (admin == null || !Integer.valueOf(1).equals(admin.getStatus())
                || admin.getRoleId() == null) {
            return "";
        }
        AdminRoleDO role = adminRoleMapper.selectById(admin.getRoleId());
        if (role == null || !Integer.valueOf(1).equals(role.getStatus())) {
            return "";
        }
        String code = role.getRoleCode() == null ? "" : role.getRoleCode().trim();
        return code.equalsIgnoreCase(ROLE_SUPER_ADMIN) ? ROLE_SUPER_ADMIN
                : code.equalsIgnoreCase(ROLE_ADMIN) ? ROLE_ADMIN
                : code.equalsIgnoreCase(ROLE_OPERATOR) ? ROLE_OPERATOR : code;
    }

    /** 角色矩阵：overview 全角色可读；其余仅 ADMIN/SUPER_ADMIN。 */
    public boolean mayRead(String role, String resource) {
        if (ROLE_ADMIN.equals(role) || ROLE_SUPER_ADMIN.equals(role)) {
            return true;
        }
        return ROLE_OPERATOR.equals(role) && "overview".equals(resource);
    }

    /** 代理 Python 内部查询；超时/失败返回降级结构（非空数据冒充）。 */
    public Map<String, Object> proxyGet(String path) {
        String url = pythonBaseUrl.replaceAll("/$", "") + path;
        try {
            HttpRequest.Builder builder = HttpRequest.newBuilder()
                    .uri(URI.create(url))
                    .timeout(Duration.ofSeconds(3))
                    .GET();
            if (adminQueryKey != null && !adminQueryKey.isBlank()) {
                builder.header("x-admin-key", adminQueryKey);
            }
            HttpResponse<String> resp = httpClient.send(builder.build(),
                    HttpResponse.BodyHandlers.ofString());
            if (resp.statusCode() == 401) {
                return Map.of("available", false, "error", "python_rejected_key");
            }
            if (resp.statusCode() != 200) {
                return Map.of("available", false,
                        "error", "python_status_" + resp.statusCode());
            }
            @SuppressWarnings("unchecked")
            Map<String, Object> body = jsonToMap(resp.body());
            body.put("available", true);
            return body;
        } catch (Exception e) {
            log.warn("助手管理查询代理失败（降级返回） path={} err={}", path, e.getMessage());
            return Map.of("available", false, "error", "python_unavailable",
                    "detail", String.valueOf(e.getMessage()));
        }
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> jsonToMap(String body) {
        try {
            return new com.fasterxml.jackson.databind.ObjectMapper()
                    .readValue(body, Map.class);
        } catch (Exception e) {
            return Map.of();
        }
    }
}
