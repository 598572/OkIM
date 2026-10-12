package com.xzll.auth.controller;

import com.xzll.auth.config.PressureTestProperties;
import com.xzll.auth.domain.UserDTO;
import com.xzll.auth.security.PressureTestGate;
import com.xzll.auth.security.PressureTestKeyFilter;
import com.xzll.auth.service.UserService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.http.MediaType;
import org.springframework.mock.env.MockEnvironment;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * 压测数据入口端到端单测（过滤器+控制器，pressure-test-data-api-v1）。
 * MockMvc standalone：无 Spring 上下文、无 DB/Redis/Nacos；
 * UserService 为 Mockito mock，验证码服务零接触。
 */
class InternalTestDataControllerTest {

    private static final String URI = "/internal/test-data/users";
    private static final String KEY = "e2e-key-456";

    private UserService userService;
    private PressureTestGate gate;
    private MockMvc mockMvc;

    @BeforeEach
    void setUp() {
        userService = mock(UserService.class);
        MockEnvironment env = new MockEnvironment();
        env.setActiveProfiles("pressure-test");
        gate = newGate(env, true, KEY);
        PressureTestKeyFilter filter = new PressureTestKeyFilter(gate);
        mockMvc = MockMvcBuilders.standaloneSetup(new InternalTestDataController(userService, gate))
                .addFilters(filter)
                .build();
    }

    private PressureTestGate newGate(MockEnvironment env, boolean enabled, String key) {
        PressureTestProperties props = new PressureTestProperties();
        props.setEnabled(enabled);
        props.setKey(key);
        return new PressureTestGate(env, props);
    }

    private void stubRegistered(String username, long uid) {
        when(userService.registerUser(any(UserDTO.class))).thenReturn(true);
        UserDTO stored = new UserDTO();
        stored.setId(uid);
        stored.setUserName(username);
        when(userService.listUsers(anyInt(), anyInt(), eq(username))).thenReturn(List.of(stored));
    }

    @Test
    void disabledGateReturns404AndNeverRegisters() throws Exception {
        // 服务级禁用：过滤器在业务前拒绝（404 对外不暴露路径存在性）
        MockEnvironment off = new MockEnvironment(); // 无 profile
        gate = newGate(off, true, KEY);
        mockMvc = MockMvcBuilders.standaloneSetup(new InternalTestDataController(userService, gate))
                .addFilters(new PressureTestKeyFilter(gate))
                .build();
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", KEY)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000001\"}"))
                .andExpect(status().isNotFound());
        verify(userService, never()).registerUser(any());
    }

    @Test
    void wrongKeyReturns401AndNeverRegisters() throws Exception {
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", "wrong-key")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000001\"}"))
                .andExpect(status().isUnauthorized());
        mockMvc.perform(post(URI)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000001\"}"))
                .andExpect(status().isUnauthorized());
        verify(userService, never()).registerUser(any());
    }

    @Test
    void bypassHeadersDoNotWork() throws Exception {
        // 入口已启用但未带密钥：旁路头不能替代密钥 → 401
        mockMvc.perform(post(URI)
                        .header("X-Admin-Id", "1")
                        .header("testMode", "true")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000001\"}"))
                .andExpect(status().isUnauthorized());
        verify(userService, never()).registerUser(any());
    }

    @Test
    void validRequestCreatesAndReturnsBusinessUserId() throws Exception {
        stubRegistered("ch08_s001", 3402552576L);
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", KEY)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000001\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1))
                .andExpect(jsonPath("$.data.userId").value("3402552576"))
                .andExpect(jsonPath("$.data.username").value("ch08_s001"));

        ArgumentCaptor<UserDTO> captor = ArgumentCaptor.forClass(UserDTO.class);
        verify(userService).registerUser(captor.capture());
        UserDTO dto = captor.getValue();
        assertEquals("ch08_s001", dto.getUserName());
        assertEquals("13800000001", dto.getPhone());
        // 结构性不可注入：DTO 只有三个字段，id/roles/status 恒为 null
        assertNull(dto.getId());
        assertNull(dto.getRoles());
        assertNull(dto.getStatus());
        // 专用入口不走验证码：verifyCode 无处设置（DTO 无该字段），无需断言其值
    }

    @Test
    void extraJsonFieldsAreIgnored() throws Exception {
        stubRegistered("ch08_s002", 42L);
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", KEY)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s002\",\"password\":\"Passw0rd2\",\"phone\":\"13800000002\","
                                + "\"id\":999,\"roles\":[\"SUPER_ADMIN\"],\"status\":0}"))
                .andExpect(jsonPath("$.code").value(1));
        ArgumentCaptor<UserDTO> captor = ArgumentCaptor.forClass(UserDTO.class);
        verify(userService).registerUser(captor.capture());
        assertNull(captor.getValue().getId());
        assertNull(captor.getValue().getRoles());
        assertNull(captor.getValue().getStatus());
    }

    @Test
    void nonNamespaceUsernameRejectedBeforeBusiness() throws Exception {
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", KEY)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"zz_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000003\"}"))
                .andExpect(jsonPath("$.code").value(-200));
        verify(userService, never()).registerUser(any());
    }

    @Test
    void duplicateRegistrationFailsExplicitly() throws Exception {
        // registerUser 内部 Assert 失败抛 IllegalArgumentException（用户已存在）
        when(userService.registerUser(any(UserDTO.class)))
                .thenThrow(new IllegalArgumentException("用户已存在"));
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", KEY)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000001\"}"))
                .andExpect(jsonPath("$.code").value(-200))
                .andExpect(jsonPath("$.msg").value("创建失败：用户已存在"));
    }

    @Test
    void lookupWithoutUniqueHitFailsClosed() throws Exception {
        when(userService.registerUser(any(UserDTO.class))).thenReturn(true);
        when(userService.listUsers(anyInt(), anyInt(), eq("ch08_s003"))).thenReturn(List.of());
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", KEY)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s003\",\"password\":\"Passw0rd1\",\"phone\":\"13800000004\"}"))
                .andExpect(jsonPath("$.code").value(-200));
    }

    @Test
    void likeMatchesFilteredToExactUsername() throws Exception {
        // like 'ch08_s001' 也会命中 ch08_s0010 —— 必须精确等值过滤
        when(userService.registerUser(any(UserDTO.class))).thenReturn(true);
        UserDTO exact = new UserDTO();
        exact.setId(7L);
        exact.setUserName("ch08_s001");
        UserDTO noise = new UserDTO();
        noise.setId(8L);
        noise.setUserName("ch08_s0010");
        when(userService.listUsers(anyInt(), anyInt(), eq("ch08_s001"))).thenReturn(List.of(exact, noise));
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", KEY)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000001\"}"))
                .andExpect(jsonPath("$.code").value(1))
                .andExpect(jsonPath("$.data.userId").value("7"));
        assertTrue(true);
    }

    @Test
    void registerReturningFalseFails() throws Exception {
        when(userService.registerUser(any(UserDTO.class))).thenReturn(false);
        mockMvc.perform(post(URI)
                        .header("X-Pressure-Test-Key", KEY)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"ch08_s004\",\"password\":\"Passw0rd1\",\"phone\":\"13800000005\"}"))
                .andExpect(jsonPath("$.code").value(-200));
    }
}
