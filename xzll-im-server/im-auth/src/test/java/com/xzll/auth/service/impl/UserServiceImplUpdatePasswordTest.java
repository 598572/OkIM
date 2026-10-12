package com.xzll.auth.service.impl;

import com.xzll.auth.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import com.baomidou.mybatisplus.core.conditions.Wrapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.security.crypto.password.PasswordEncoder;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 走查12项#3 第二层存量 bug 回归：updatePassword/resetPassword 曾用
 * selectById（主键 id=自增 61/62）查业务 userId（146537663488 等）——恒 0 行
 * → 恒「密码修改失败」。修复后按 user_id 列查询、按主键 id 更新。
 */
@ExtendWith(org.mockito.junit.jupiter.MockitoExtension.class)
class UserServiceImplUpdatePasswordTest {

    @Mock
    private PasswordEncoder passwordEncoder;

    @Mock
    private ImUserMapper imUserMapper;

    @InjectMocks
    private UserServiceImpl service;

    private ImUserDO row(long pkId, String userId, String passwordHash) {
        ImUserDO row = new ImUserDO();
        row.setId(pkId);
        row.setUserId(userId);
        row.setPassword(passwordHash);
        return row;
    }

    @Test
    void updatePassword_byBusinessUserId_updatesByPk() {
        when(imUserMapper.selectOne(any(Wrapper.class)))
                .thenReturn(row(61L, "146537663488", "$2a$10$oldhash"));
        when(passwordEncoder.matches("oldPass123", "$2a$10$oldhash")).thenReturn(true);
        when(passwordEncoder.encode("newPass456")).thenReturn("$2a$10$newhash");
        when(imUserMapper.updateById(any(ImUserDO.class))).thenReturn(1);

        assertTrue(service.updatePassword("146537663488", "oldPass123", "newPass456"));

        ArgumentCaptor<ImUserDO> captor = ArgumentCaptor.forClass(ImUserDO.class);
        verify(imUserMapper).updateById(captor.capture());
        // 更新必须挂主键 id=61（业务 userId 列不做更新键）
        assertEquals(61L, captor.getValue().getId());
        assertEquals("$2a$10$newhash", captor.getValue().getPassword());
    }

    @Test
    void updatePassword_userNotFound_returnsFalse() {
        when(imUserMapper.selectOne(any(Wrapper.class))).thenReturn(null);

        assertFalse(service.updatePassword("999", "oldPass123", "newPass456"));
        verify(imUserMapper, never()).updateById(any(ImUserDO.class));
    }

    @Test
    void updatePassword_wrongOldPassword_throws() {
        when(imUserMapper.selectOne(any(Wrapper.class)))
                .thenReturn(row(61L, "146537663488", "$2a$10$oldhash"));
        when(passwordEncoder.matches("wrongOld", "$2a$10$oldhash")).thenReturn(false);

        assertThrows(RuntimeException.class,
                () -> service.updatePassword("146537663488", "wrongOld", "newPass456"));
        verify(imUserMapper, never()).updateById(any(ImUserDO.class));
    }
}
