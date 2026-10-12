package com.xzll.console.controller;

import com.xzll.console.mapper.AdminMapper;
import com.xzll.console.mapper.AdminRoleMapper;
import com.xzll.console.service.AssistantAdminService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.Mockito;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import java.util.List;
import java.util.Map;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * E5：助手管理查询——角色矩阵、Python 降级（standalone MockMvc，不起完整上下文）。
 */
class AssistantAdminControllerTest {

    private AdminMapper adminMapper;
    private AdminRoleMapper adminRoleMapper;
    private AssistantAdminService service;
    private MockMvc mockMvc;

    @BeforeEach
    void setUp() {
        adminMapper = mock(AdminMapper.class);
        adminRoleMapper = mock(AdminRoleMapper.class);
        service = Mockito.spy(new AssistantAdminService(adminMapper, adminRoleMapper));
        Mockito.doReturn(Map.of("host", "http://py")).when(service)
                .proxyGet(org.mockito.ArgumentMatchers.anyString());
        mockMvc = MockMvcBuilders.standaloneSetup(new AssistantAdminController(service))
                .build();
    }

    private void stubAdmin(String adminId, String roleCode) {
        com.xzll.console.entity.AdminDO admin = new com.xzll.console.entity.AdminDO();
        admin.setAdminId(adminId);
        admin.setStatus(1);
        admin.setRoleId(1L);
        when(adminMapper.selectOne(any())).thenReturn(admin);
        com.xzll.console.entity.AdminRoleDO role = new com.xzll.console.entity.AdminRoleDO();
        role.setStatus(1);
        role.setRoleCode(roleCode);
        when(adminRoleMapper.selectById(1L)).thenReturn(role);
    }

    @Test
    void operator_can_read_overview_only() throws Exception {
        stubAdmin("op-1", "OPERATOR");
        Mockito.doReturn(Map.of("available", true,
                "by_status", Map.of("SUCCEEDED", 2), "success_rate", 1.0))
                .when(service).proxyGet("/internal/v1/assistant/overview?hours=24");
        mockMvc.perform(get("/api/admin/assistant/overview").header("X-Admin-Id", "op-1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.available").value(true))
                .andExpect(jsonPath("$.data.success_rate").value(1.0));
        mockMvc.perform(get("/api/admin/assistant/tasks").header("X-Admin-Id", "op-1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data").doesNotExist())
                .andExpect(jsonPath("$.msg").exists());
    }

    @Test
    void admin_reads_tasks_and_evaluations() throws Exception {
        stubAdmin("ad-1", "ADMIN");
        Mockito.doReturn(Map.of("available", true,
                "tasks", List.of(Map.of("task_id", "t1"))))
                .when(service).proxyGet("/internal/v1/assistant/tasks?limit=20");
        Mockito.doReturn(Map.of("available", true, "batches", List.of()))
                .when(service).proxyGet("/internal/v1/assistant/evaluations");
        mockMvc.perform(get("/api/admin/assistant/tasks").header("X-Admin-Id", "ad-1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.tasks[0].task_id").value("t1"));
        mockMvc.perform(get("/api/admin/assistant/evaluations")
                        .header("X-Admin-Id", "ad-1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.available").value(true));
    }

    @Test
    void python_unavailable_degrades_not_empty_success() throws Exception {
        stubAdmin("ad-1", "SUPER_ADMIN");
        Mockito.doReturn(Map.of("available", false, "error", "python_unavailable"))
                .when(service).proxyGet("/internal/v1/assistant/tasks?limit=20");
        mockMvc.perform(get("/api/admin/assistant/tasks").header("X-Admin-Id", "ad-1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.available").value(false))
                .andExpect(jsonPath("$.data.error").value("python_unavailable"));
    }

    @Test
    void unknown_role_denied_everything() throws Exception {
        stubAdmin("ghost", "");
        mockMvc.perform(get("/api/admin/assistant/overview").header("X-Admin-Id", "ghost"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data").doesNotExist())
                .andExpect(jsonPath("$.msg").exists());
    }

    @Test
    void task_detail_and_trace_routed_to_python() throws Exception {
        stubAdmin("ad-1", "SUPER_ADMIN");
        Mockito.doReturn(Map.of("available", true, "task_id", "t-9"))
                .when(service).proxyGet("/internal/v1/assistant/tasks/t-9");
        Mockito.doReturn(Map.of("available", true, "trace_status", "ok", "spans",
                List.of()))
                .when(service).proxyGet("/internal/v1/assistant/tasks/t-9/trace");
        mockMvc.perform(get("/api/admin/assistant/tasks/t-9").header("X-Admin-Id", "ad-1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.task_id").value("t-9"));
        mockMvc.perform(get("/api/admin/assistant/tasks/t-9/trace")
                        .header("X-Admin-Id", "ad-1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.trace_status").value("ok"));
    }
}
