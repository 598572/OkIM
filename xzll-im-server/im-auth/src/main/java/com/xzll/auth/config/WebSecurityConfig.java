package com.xzll.auth.config;

import com.xzll.auth.security.PressureTestGate;
import com.xzll.auth.security.PressureTestKeyFilter;
import com.xzll.auth.service.impl.UserServiceImpl;
import lombok.RequiredArgsConstructor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.authentication.AuthenticationManager;
import org.springframework.security.authentication.AuthenticationProvider;
import org.springframework.security.authentication.dao.DaoAuthenticationProvider;
import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.authentication.configuration.AuthenticationConfiguration;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.annotation.web.configuration.EnableWebSecurity;
import org.springframework.security.config.annotation.web.configurers.AbstractHttpConfigurer;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.access.intercept.AuthorizationFilter;


/**
 * @Author: hzz
 * @Date: 2024/6/10 11:06:10
 * @Description: Web安全配置（Spring Boot 3.x + Spring Security 6.x）
 * 替代旧版的 WebSecurityConfigurerAdapter
 * 
 * 注意：PasswordEncoder 已移至 PasswordEncoderConfig，避免循环依赖
 */
@Configuration
@EnableWebSecurity
@RequiredArgsConstructor
public class WebSecurityConfig {

    private final UserServiceImpl userDetailsService;
    private final PasswordEncoder passwordEncoder;
    private final PressureTestGate pressureTestGate;

    /**
     * 认证提供者 - 使用自定义的UserDetailsService和PasswordEncoder
     */
    @Bean
    public AuthenticationProvider authenticationProvider() {
        DaoAuthenticationProvider authProvider = new DaoAuthenticationProvider();
        authProvider.setUserDetailsService(userDetailsService);
        authProvider.setPasswordEncoder(passwordEncoder);
        return authProvider;
    }

    /**
     * 认证管理器
     */
    @Bean
    public AuthenticationManager authenticationManager(AuthenticationConfiguration authenticationConfiguration) throws Exception {
        return authenticationConfiguration.getAuthenticationManager();
    }

    /**
     * 安全过滤器链配置
     * Spring Security 6.x 使用 SecurityFilterChain 替代 WebSecurityConfigurerAdapter
     */
    @Bean
    public SecurityFilterChain securityFilterChain(HttpSecurity http) throws Exception {
        http
                // 禁用CSRF（因为使用JWT，无状态认证）
                .csrf(AbstractHttpConfigurer::disable)
                // 配置请求授权规则
                .authorizeHttpRequests(authorize -> authorize
                        // OAuth2相关接口放行
                        .requestMatchers("/oauth/**").permitAll()
                        // 用户注册接口放行
                        .requestMatchers("/user/register").permitAll()
                        // 验证码接口放行（注册前使用，无需认证）
                        .requestMatchers("/verify/code/**").permitAll()
                        // 设备管理接口放行（网关已做JWT鉴权并注入X-User-Id，与/oauth/logout鉴权模型一致）
                        .requestMatchers("/api/device/**").permitAll()
                        // 修改密码放行（走查12项#3：唯一「过网关RBAC且到达本服务」的/user/**
                        // 端点，此前落入 anyRequest().authenticated() 被 HTTP Basic 恒 401——
                        // 走查实锤「密码修改失败请检查网络」）。信任模型与 /api/device/** 一致：
                        // 网关JWT+RBAC已认证、InternalAuthFilter密钥门先行、Controller 锁定
                        // X-User-Id 身份头（只能改本人，IDOR 关闭）。
                        .requestMatchers("/user/change-password").permitAll()
                        // 资源权限管理接口放行（本服务无JWT资源服务器，网关转发的Bearer不解析，
                        // anyRequest().authenticated()会401；访问控制由网关JWT+RBAC ADMIN角色把关，
                        // 直连无x-internal-key先被InternalAuthFilter密钥门拒绝；ResourceController
                        // 不读身份头，放行不引入伪造面——与/api/device/**同一信任模型）
                        .requestMatchers("/api/resource/**").permitAll()
                        // 健康检查接口放行
                        .requestMatchers("/actuator/**").permitAll()
                        // RSA公钥接口放行（Gateway需要获取公钥验证JWT）
                        .requestMatchers("/rsa/publicKey").permitAll()
                        // JWK接口放行（用于获取公钥）
                        .requestMatchers("/.well-known/jwks.json").permitAll()
                        // Swagger文档放行
                        .requestMatchers("/swagger-ui/**", "/v3/api-docs/**", "/swagger-resources/**").permitAll()
                        // 其他请求需要认证
                        .anyRequest().authenticated()
                )
                // 配置会话管理 - 无状态
                .sessionManagement(session -> session
                        .sessionCreationPolicy(SessionCreationPolicy.STATELESS)
                )
                // 配置认证提供者
                .authenticationProvider(authenticationProvider())
                // 配置HTTP Basic认证（用于OAuth2客户端认证）
                .httpBasic(Customizer.withDefaults())
                // 压测数据入口密钥过滤器（pressure-test-data-api-v1）：在授权判定前完成
                // 专用路径的门控（禁用404/密钥错401/通过则注入一次性认证）；
                // 不新增 permitAll——未通过密钥校验的请求仍走 anyRequest().authenticated()。
                // 刻意在链构造时 new（不注册为 Bean）：避免 Boot 把 Filter Bean 自动注册到
                // Servlet 容器造成双重执行，也避免与 Gate 的构造循环。
                .addFilterBefore(new PressureTestKeyFilter(pressureTestGate), AuthorizationFilter.class);

        return http.build();
    }
}
