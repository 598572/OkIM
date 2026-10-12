package com.xzll.auth.config;

import com.xzll.auth.controller.InternalTestDataController;
import com.xzll.auth.security.PressureTestGate;
import com.xzll.auth.service.UserService;
import com.xzll.auth.service.impl.UserServiceImpl;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.mockito.Mockito;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.mock.web.MockServletContext;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.web.FilterChainProxy;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import org.springframework.web.context.support.AnnotationConfigWebApplicationContext;

import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.when;
import static org.springframework.http.MediaType.APPLICATION_JSON;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * 真实安全链接线测试（pressure-test-data-api-v1 round 3）。
 * 加载【实际的】WebSecurityConfig + SecurityFilterChain（@EnableWebSecurity 全套基础设施），
 * 仅 mock 必要依赖（UserServiceImpl/UserService），不加载 Nacos/DB/Redis、
 * 不启动完整 Boot 上下文。验证：默认禁用、正确/错误/缺失密钥、prod 混用拒绝、
 * 请求结束 SecurityContext 清理。
 */
class WebSecurityChainTest {

    private static final String URI = "/internal/test-data/users";
    private static final String KEY = "chain-test-key";

    private AnnotationConfigWebApplicationContext ctx;

    private MockMvc build(String... profiles) {
        ctx = new AnnotationConfigWebApplicationContext();
        ctx.register(WebSecurityConfig.class, TestBeans.class);
        if (profiles.length > 0) {
            ctx.getEnvironment().setActiveProfiles(profiles);
        }
        ctx.setServletContext(new MockServletContext());
        ctx.refresh();
        FilterChainProxy chain = ctx.getBean(FilterChainProxy.class); // springSecurityFilterChain
        InternalTestDataController controller = ctx.getBean(InternalTestDataController.class);
        return MockMvcBuilders.standaloneSetup(controller)
                .addFilters(chain) // 真实 SecurityFilterChain（含内联构造的 PressureTestKeyFilter）
                .build();
    }

    private PressureTestProperties props() {
        return ctx.getBean(PressureTestProperties.class);
    }

    private UserService userService() {
        return ctx.getBean("userService", UserService.class);
    }

    @AfterEach
    void tearDown() {
        if (ctx != null) {
            ctx.close();
        }
    }

    private String body() {
        return "{\"username\":\"ch08_s001\",\"password\":\"Passw0rd1\",\"phone\":\"13800000001\"}";
    }

    @Test
    void disabledByDefaultRejectsWith404BeforeBusiness() throws Exception {
        MockMvc mvc = build(); // 无 profile
        props().setEnabled(true); // 即使配置开启：缺 pressure-test profile 仍禁用
        props().setKey(KEY);
        mvc.perform(post(URI).header("X-Pressure-Test-Key", KEY)
                        .contentType(APPLICATION_JSON).content(body()))
                .andExpect(status().isNotFound());
        Mockito.verify(userService(), Mockito.never()).registerUser(any());
    }

    @Test
    void enabledProfileWithCorrectKeyReachesController() throws Exception {
        MockMvc mvc = build("pressure-test");
        props().setEnabled(true);
        props().setKey(KEY);
        UserService svc = userService();
        when(svc.registerUser(any())).thenReturn(true);
        com.xzll.auth.domain.UserDTO stored = new com.xzll.auth.domain.UserDTO();
        stored.setId(3402552576L);
        stored.setUserName("ch08_s001");
        when(svc.listUsers(Mockito.anyInt(), Mockito.anyInt(), Mockito.eq("ch08_s001")))
                .thenReturn(java.util.List.of(stored));

        mvc.perform(post(URI).header("X-Pressure-Test-Key", KEY)
                        .contentType(APPLICATION_JSON).content(body()))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1))
                .andExpect(jsonPath("$.data.userId").value("3402552576"));
        Mockito.verify(svc).registerUser(any());
    }

    @Test
    void wrongOrMissingKeyRejected401() throws Exception {
        MockMvc mvc = build("pressure-test");
        props().setEnabled(true);
        props().setKey(KEY);
        mvc.perform(post(URI).header("X-Pressure-Test-Key", "wrong")
                        .contentType(APPLICATION_JSON).content(body()))
                .andExpect(status().isUnauthorized());
        mvc.perform(post(URI).contentType(APPLICATION_JSON).content(body()))
                .andExpect(status().isUnauthorized());
        Mockito.verify(userService(), Mockito.never()).registerUser(any());
    }

    @Test
    void productionProfileMixedWithPressureTestRejected() throws Exception {
        MockMvc mvc = build("pressure-test", "prod");
        props().setEnabled(true);
        props().setKey(KEY);
        mvc.perform(post(URI).header("X-Pressure-Test-Key", KEY)
                        .contentType(APPLICATION_JSON).content(body()))
                .andExpect(status().isNotFound());
        Mockito.verify(userService(), Mockito.never()).registerUser(any());
    }

    @Test
    void securityContextClearedAfterRequest() throws Exception {
        MockMvc mvc = build("pressure-test");
        props().setEnabled(true);
        props().setKey(KEY);
        UserService svc = userService();
        when(svc.registerUser(any())).thenReturn(true);
        com.xzll.auth.domain.UserDTO stored = new com.xzll.auth.domain.UserDTO();
        stored.setId(7L);
        stored.setUserName("ch08_s001");
        when(svc.listUsers(Mockito.anyInt(), Mockito.anyInt(), Mockito.eq("ch08_s001")))
                .thenReturn(java.util.List.of(stored));

        mvc.perform(post(URI).header("X-Pressure-Test-Key", KEY)
                        .contentType(APPLICATION_JSON).content(body()))
                .andExpect(status().isOk());
        // 过滤器 finally 必须清理一次性认证（MockMvc 在当前线程执行，可直接断言）
        assertNull(org.springframework.security.core.context.SecurityContextHolder
                .getContext().getAuthentication());
    }

    @Configuration
    static class TestBeans {

        @Bean
        PressureTestProperties pressureTestProperties() {
            return new PressureTestProperties();
        }

        @Bean
        PressureTestGate pressureTestGate(org.springframework.core.env.Environment env,
                                          PressureTestProperties props) {
            return new PressureTestGate(env, props);
        }

        // Mockito mock 保留父类 @Resource 字段 → Spring 会注入：补齐缺失依赖为 mock
        @Bean
        UserServiceImpl userServiceImpl(com.xzll.auth.mapper.ImUserMapper mapper,
                                        com.xzll.common.util.msgId.SnowflakeIdService snowflake,
                                        com.xzll.auth.mapper.ImAdminUserMapper adminMapper) {
            UserServiceImpl mock = Mockito.mock(UserServiceImpl.class);
            org.springframework.test.util.ReflectionTestUtils.setField(mock, "imUserMapper", mapper);
            org.springframework.test.util.ReflectionTestUtils.setField(mock, "snowflakeIdService", snowflake);
            // SEC-22: 新增 im_admin_user mapper 依赖同步补齐（测试基建适配）
            org.springframework.test.util.ReflectionTestUtils.setField(mock, "imAdminUserMapper", adminMapper);
            return mock;
        }

        @Bean
        UserService userService() {
            return Mockito.mock(UserService.class);
        }

        @Bean
        com.xzll.auth.mapper.ImUserMapper imUserMapper() {
            return Mockito.mock(com.xzll.auth.mapper.ImUserMapper.class);
        }

        @Bean
        com.xzll.auth.mapper.ImAdminUserMapper imAdminUserMapper() {
            return Mockito.mock(com.xzll.auth.mapper.ImAdminUserMapper.class);
        }

        @Bean
        com.xzll.common.util.msgId.SnowflakeIdService snowflakeIdService() {
            return Mockito.mock(com.xzll.common.util.msgId.SnowflakeIdService.class);
        }

        @Bean
        PasswordEncoder passwordEncoder() {
            return new BCryptPasswordEncoder();
        }

        @Bean
        InternalTestDataController internalTestDataController(UserService userService, PressureTestGate gate) {
            return new InternalTestDataController(userService, gate);
        }

        // Spring Security 6.3 的 requestMatchers(String) 需要 MVC introspector
        //（生产 Boot 上下文自带；这里补测试上下文缺的 bean，不改生产配置）
        @Bean
        org.springframework.web.servlet.handler.HandlerMappingIntrospector mvcHandlerMappingIntrospector() {
            return new org.springframework.web.servlet.handler.HandlerMappingIntrospector();
        }
    }
}
