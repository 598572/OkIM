package com.xzll.business.service.impl;

import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupInfoCacheService;
import com.xzll.business.service.GroupSystemMsgService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-permissions 批次4：muteAll 全员禁言开关。
 *
 * 群主/管理员可操作；普通成员拒。成功后落 all_muted + 写 group:info 缓存 + 广播。
 */
@ExtendWith(MockitoExtension.class)
class ImGroupServiceImplMuteAllTest {

    @Mock
    private ImGroupMapper imGroupMapper;
    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;
    @Mock
    private GroupInfoCacheService groupInfoCacheService;
    @Mock
    private GroupSystemMsgService groupSystemMsgService;

    @InjectMocks
    private ImGroupServiceImpl service;

    @Test
    void owner_muteAll_succeeds() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("owner", 1));
        when(imGroupMapper.updateById(any())).thenReturn(1);

        boolean ok = service.muteAll("g1", 1, "owner");

        assertTrue(ok);
        verify(imGroupMapper).updateById(any());
        verify(groupInfoCacheService).upsertAllMuted("g1", 1);
        verify(groupSystemMsgService).sendSystemMessage(eq("g1"), anyString());
    }

    @Test
    void admin_muteAll_succeeds() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("adm", 2));
        when(imGroupMapper.updateById(any())).thenReturn(1);

        boolean ok = service.muteAll("g1", 1, "adm");

        assertTrue(ok);
        verify(groupInfoCacheService).upsertAllMuted("g1", 1);
    }

    @Test
    void plainMember_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("u", 3));

        boolean ok = service.muteAll("g1", 1, "u");

        assertFalse(ok);
        verify(imGroupMapper, never()).updateById(any());
        verify(groupInfoCacheService, never()).upsertAllMuted(anyString(), any());
    }

    private ImGroup group() {
        ImGroup g = new ImGroup();
        g.setGroupId("g1");
        g.setOwnerId("owner");
        g.setStatus(1);
        return g;
    }

    private ImGroupMember member(String userId, int role) {
        ImGroupMember m = new ImGroupMember();
        m.setGroupId("g1");
        m.setUserId(userId);
        m.setMemberRole(role);
        return m;
    }
}
