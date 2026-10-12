package com.xzll.auth.service.impl;

import com.xzll.auth.constant.AuthConstant;
import com.xzll.auth.entity.ImAdminUser;
import com.xzll.auth.mapper.ImAdminUserMapper;
import com.xzll.auth.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;
import org.springframework.security.core.GrantedAuthority;
import org.springframework.security.core.userdetails.UserDetails;

import java.util.List;
import java.util.stream.Collectors;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.when;

/**
 * SEC-22 注册角色修复单测（CWE-269）：
 * 角色不再无条件 ADMIN——admin 表成员→ROLE_ADMIN，普通用户→ROLE_USER（Spring Security ROLE_ 前缀）。
 */
@ExtendWith(org.mockito.junit.jupiter.MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class UserServiceImplRoleTest {

    @Mock
    private ImUserMapper imUserMapper;

    @Mock
    private ImAdminUserMapper imAdminUserMapper;

    @InjectMocks
    private UserServiceImpl service;

    private ImUserDO userRow(String userId, String userName, String passwordHash) {
        ImUserDO row = new ImUserDO();
        row.setUserId(userId);
        row.setUserName(userName);
        row.setPassword(passwordHash);
        return row;
    }

    private void stubUser(String userId) {
        when(imUserMapper.selectOne(any(QueryWrapper.class)))
                .thenReturn(userRow(userId, "user" + userId, "$2a$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy"));
    }

    private List<String> authoritiesOf(String userId) {
        UserDetails details = service.loadUserByUsername(userId);
        return details.getAuthorities().stream()
                .map(GrantedAuthority::getAuthority)
                .collect(Collectors.toList());
    }

    /** 普通用户（不在 im_admin_user）→ authorities=["USER"]（无前缀——网关两侧各加 ROLE_ 相互抵消） */
    @Test
    void sec22_regularUserGetsRoleUser() {
        stubUser("111");
        when(imAdminUserMapper.selectById("111")).thenReturn(null);

        List<String> authorities = authoritiesOf("111");

        assertTrue(authorities.contains("USER"), "普通用户应为 USER(无前缀): " + authorities);
        assertEquals(List.of("USER"), authorities);
    }

    /** im_admin_user 表成员 → authorities=["ROLE_ADMIN"] */
    @Test
    void sec22_adminTableMemberGetsRoleAdmin() {
        stubUser("999");
        ImAdminUser adminRow = new ImAdminUser();
        adminRow.setUserId(999L);
        when(imAdminUserMapper.selectById("999")).thenReturn(adminRow);

        List<String> authorities = authoritiesOf("999");

        assertEquals(List.of("ADMIN"), authorities);
    }

    /** admin 表查询异常 → fail-closed 降为 ROLE_USER（不因 DB 故障提权） */
    @Test
    void sec22_adminQueryFailureFallsBackToUser() {
        stubUser("111");
        when(imAdminUserMapper.selectById("111")).thenThrow(new RuntimeException("db down"));

        List<String> authorities = authoritiesOf("111");

        assertEquals(List.of("USER"), authorities);
    }

    /** AuthConstant 语义：默认角色值=USER、ADMIN_ROLE=ADMIN（SEC-22 修复锚点） */
    @Test
    void sec22_constantsSemantics() {
        assertEquals("USER", AuthConstant.DEFAULT_USER_ROLE);
        assertEquals("ADMIN", AuthConstant.ADMIN_ROLE);
    }

    /** 双重前缀防回归：写入值必须无 ROLE_ 前缀（网关两侧各加前缀相互抵消，见 AuthConstant.ROLE_PREFIX 注释） */
    @Test
    void sec22_authorityMustNotCarryPrefix() {
        stubUser("111");
        when(imAdminUserMapper.selectById("111")).thenReturn(null);
        stubUser("999");
        ImAdminUser adminRow = new ImAdminUser();
        adminRow.setUserId(999L);
        when(imAdminUserMapper.selectById("999")).thenReturn(adminRow);

        for (List<String> a : List.of(authoritiesOf("111"), authoritiesOf("999"))) {
            for (String authority : a) {
                org.junit.jupiter.api.Assertions.assertFalse(
                        authority.startsWith("ROLE_"), "禁止双重前缀: " + authority);
            }
        }
    }
}
