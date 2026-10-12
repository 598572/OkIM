package com.xzll.console.controller;

import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.console.service.AssistantAdminService;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * E5：助手运行概览/任务记录/评测结果——管理端只读查询（浏览器 → console → Python）。
 *
 * 权限：AdminAuthenticationFilter 完成登录校验并注入 X-Admin-Id；本控制器对每个
 * 接口独立执行角色矩阵（OPERATOR 仅概览；ADMIN/SUPER_ADMIN 读任务与评测）。
 * 浏览器不持有 Python 内部凭据；Python 不可用时返回降级结构（available=false）。
 */
@Slf4j
@RestController
@RequestMapping("/api/admin/assistant")
public class AssistantAdminController {

    @Autowired
    private AssistantAdminService service;

    /** standalone 测试用构造器。 */
    public AssistantAdminController(AssistantAdminService service) {
        this.service = service;
    }

    public AssistantAdminController() {
    }

    @GetMapping("/overview")
    public WebBaseResponse<Map<String, Object>> overview(
            @RequestHeader(value = "X-Admin-Id", required = false) String adminId,
            @RequestParam(defaultValue = "24") Integer hours) {
        if (!service.mayRead(service.resolveRole(adminId), "overview")) {
            return WebBaseResponse.returnResultError("无权访问助手运行概览");
        }
        return WebBaseResponse.returnResultSuccess(
                service.proxyGet("/internal/v1/assistant/overview?hours=" + hours));
    }

    @GetMapping("/tasks")
    public WebBaseResponse<Map<String, Object>> tasks(
            @RequestHeader(value = "X-Admin-Id", required = false) String adminId,
            @RequestParam(required = false) String status,
            @RequestParam(defaultValue = "20") Integer limit) {
        if (!service.mayRead(service.resolveRole(adminId), "tasks")) {
            return WebBaseResponse.returnResultError("无权访问助手任务记录");
        }
        String qs = (status == null || status.isBlank()) ? "" : ("&status=" + status);
        return WebBaseResponse.returnResultSuccess(
                service.proxyGet("/internal/v1/assistant/tasks?limit=" + limit + qs));
    }

    @GetMapping("/tasks/{taskId}")
    public WebBaseResponse<Map<String, Object>> taskDetail(
            @RequestHeader(value = "X-Admin-Id", required = false) String adminId,
            @PathVariable String taskId) {
        if (!service.mayRead(service.resolveRole(adminId), "tasks")) {
            return WebBaseResponse.returnResultError("无权访问助手任务详情");
        }
        return WebBaseResponse.returnResultSuccess(
                service.proxyGet("/internal/v1/assistant/tasks/" + taskId));
    }

    @GetMapping("/tasks/{taskId}/trace")
    public WebBaseResponse<Map<String, Object>> taskTrace(
            @RequestHeader(value = "X-Admin-Id", required = false) String adminId,
            @PathVariable String taskId) {
        if (!service.mayRead(service.resolveRole(adminId), "tasks")) {
            return WebBaseResponse.returnResultError("无权访问助手执行轨迹");
        }
        return WebBaseResponse.returnResultSuccess(
                service.proxyGet("/internal/v1/assistant/tasks/" + taskId + "/trace"));
    }

    @GetMapping("/evaluations")
    public WebBaseResponse<Map<String, Object>> evaluations(
            @RequestHeader(value = "X-Admin-Id", required = false) String adminId) {
        if (!service.mayRead(service.resolveRole(adminId), "evaluations")) {
            return WebBaseResponse.returnResultError("无权访问评测结果");
        }
        return WebBaseResponse.returnResultSuccess(
                service.proxyGet("/internal/v1/assistant/evaluations"));
    }

    @GetMapping("/evaluations/{runId}")
    public WebBaseResponse<Map<String, Object>> evaluationDetail(
            @RequestHeader(value = "X-Admin-Id", required = false) String adminId,
            @PathVariable String runId,
            @RequestParam(required = false) String verdict) {
        if (!service.mayRead(service.resolveRole(adminId), "evaluations")) {
            return WebBaseResponse.returnResultError("无权访问评测详情");
        }
        String qs = (verdict == null || verdict.isBlank()) ? "" : ("?verdict=" + verdict);
        return WebBaseResponse.returnResultSuccess(
                service.proxyGet("/internal/v1/assistant/evaluations/" + runId + qs));
    }
}
