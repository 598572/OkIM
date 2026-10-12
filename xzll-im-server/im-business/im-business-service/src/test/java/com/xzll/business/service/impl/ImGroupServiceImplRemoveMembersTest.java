package com.xzll.business.service.impl;

import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupMembersCacheService;
import com.xzll.business.service.GroupSystemMsgService;
import com.xzll.business.service.UserGroupCacheService;
import com.xzll.common.pojo.request.RemoveGroupMemberAO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-permissions 1.2/1.3：removeGroupMembers 权限矩阵对齐。
 *
 * 矩阵（见 spec）：踢人 — 群主(1)✓(除自己/群主)；管理员(2)✓(仅普通成员)；普通成员(3)✗。
 * 约束：不能踢自己、不能踢群主、管理员不能踢管理员。
 * 同时钉死：踢人成功后必须同步移除 group:members 缓存（1.1 地基对齐）。
 */
@ExtendWith(MockitoExtension.class)
class ImGroupServiceImplRemoveMembersTest {

    private static final String GROUP_ID = "g1";
    private static final String OWNER_ID = "owner";

    @Mock
    private ImGroupMapper imGroupMapper;
    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;
    @Mock
    private UserGroupCacheService userGroupCacheService;
    @Mock
    private GroupMembersCacheService groupMembersCacheService;
    @Mock
    private GroupSystemMsgService groupSystemMsgService;

    @InjectMocks
    private ImGroupServiceImpl service;

    @Test
    void plainMember_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("u", 3)); // 普通成员操作人

        int count = service.removeGroupMembers(req("u", List.of("victim")));

        assertEquals(0, count);
        verify(imGroupMemberMapper, never()).updateById(any());
        verify(groupMembersCacheService, never()).removeMembers(any(), anyList());
    }

    @Test
    void admin_kicksNormalMember_succeeds() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("adm", 2), member("vic", 3));
        when(imGroupMemberMapper.updateById(any())).thenReturn(1);

        int count = service.removeGroupMembers(req("adm", List.of("vic")));

        assertEquals(1, count);
        verify(imGroupMemberMapper).updateById(any());
        verify(groupMembersCacheService).removeMembers(GROUP_ID, List.of("vic"));
        verify(userGroupCacheService).onBatchUserQuitGroup(List.of("vic"), GROUP_ID);
    }

    @Test
    void admin_kicksAdmin_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("adm", 2), member("adm2", 2));

        int count = service.removeGroupMembers(req("adm", List.of("adm2")));

        assertEquals(0, count);
        verify(imGroupMemberMapper, never()).updateById(any());
        verify(groupMembersCacheService, never()).removeMembers(any(), anyList());
    }

    @Test
    void admin_kicksOwner_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("adm", 2));

        int count = service.removeGroupMembers(req("adm", List.of(OWNER_ID)));

        assertEquals(0, count);
        verify(imGroupMemberMapper, never()).updateById(any());
        verify(groupMembersCacheService, never()).removeMembers(any(), anyList());
    }

    @Test
    void admin_kicksSelf_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("adm", 2));

        int count = service.removeGroupMembers(req("adm", List.of("adm")));

        assertEquals(0, count);
        verify(imGroupMemberMapper, never()).updateById(any());
        verify(groupMembersCacheService, never()).removeMembers(any(), anyList());
    }

    @Test
    void owner_kicksAdmin_succeeds() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member(OWNER_ID, 1), member("adm", 2));
        when(imGroupMemberMapper.updateById(any())).thenReturn(1);

        int count = service.removeGroupMembers(req(OWNER_ID, List.of("adm")));

        assertEquals(1, count);
        verify(imGroupMemberMapper).updateById(any());
        verify(groupMembersCacheService).removeMembers(GROUP_ID, List.of("adm"));
        verify(userGroupCacheService).onBatchUserQuitGroup(List.of("adm"), GROUP_ID);
    }

    @Test
    void owner_kicksSelf_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group());
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member(OWNER_ID, 1));

        int count = service.removeGroupMembers(req(OWNER_ID, List.of(OWNER_ID)));

        assertEquals(0, count);
        verify(imGroupMemberMapper, never()).updateById(any());
        verify(groupMembersCacheService, never()).removeMembers(any(), anyList());
    }

    // ---------- helpers ----------

    private ImGroup group() {
        ImGroup g = new ImGroup();
        g.setGroupId(GROUP_ID);
        g.setOwnerId(OWNER_ID);
        g.setStatus(1);
        return g;
    }

    private ImGroupMember member(String userId, int role) {
        ImGroupMember m = new ImGroupMember();
        m.setGroupId(GROUP_ID);
        m.setUserId(userId);
        m.setMemberRole(role);
        m.setStatus(1);
        return m;
    }

    private RemoveGroupMemberAO req(String operatorId, List<String> memberIds) {
        RemoveGroupMemberAO r = new RemoveGroupMemberAO();
        r.setGroupId(GROUP_ID);
        r.setOperatorId(operatorId);
        r.setMemberIds(memberIds);
        return r;
    }
}
