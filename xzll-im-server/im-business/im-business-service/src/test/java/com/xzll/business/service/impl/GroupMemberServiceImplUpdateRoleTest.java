package com.xzll.business.service.impl;

import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupMembersCacheService;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RedissonClient;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-permissions 1.1：updateMemberRole 改角色后必须刷新 group:members 角色缓存。
 *
 * 设/取消管理员改变了 memberRole，若不同步角色缓存，新管理员的撤回/禁言权限校验
 * （读 group:members）将读到旧角色，导致权限态不一致。
 */
@ExtendWith(MockitoExtension.class)
class GroupMemberServiceImplUpdateRoleTest {

    @Mock
    private ImGroupMemberMapper groupMemberMapper;
    @Mock
    private RedissonUtils redissonUtils;
    @Mock
    private RedissonClient redissonClient;
    @Mock
    private GroupMembersCacheService groupMembersCacheService;
    @Mock
    private com.xzll.business.service.GroupSystemMsgService groupSystemMsgService;

    @InjectMocks
    private GroupMemberServiceImpl service;

    @Test
    void updateMemberRole_writesRoleCacheAfterChange() {
        ImGroupMember operator = member("owner", 1);
        ImGroupMember target = member("u2", 3);
        when(groupMemberMapper.selectOne(any())).thenReturn(operator, target);
        when(groupMemberMapper.update(any(), any())).thenReturn(1);
        when(redissonUtils.delete(anyString())).thenReturn(true);

        assertDoesNotThrow(() -> service.updateMemberRole("g1", "u2", "admin", "owner"));

        // 设为管理员后角色缓存应写入新角色 2
        verify(groupMembersCacheService).upsertMember("g1", "u2", 2, 0);
    }

    private ImGroupMember member(String userId, int role) {
        ImGroupMember m = new ImGroupMember();
        m.setGroupId("g1");
        m.setUserId(userId);
        m.setMemberRole(role);
        m.setMuteFlag(0); // 默认未禁言
        return m;
    }
}
