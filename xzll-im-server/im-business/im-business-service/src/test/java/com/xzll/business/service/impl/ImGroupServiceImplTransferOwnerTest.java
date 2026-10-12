package com.xzll.business.service.impl;

import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupMembersCacheService;
import com.xzll.business.service.GroupSystemMsgService;
import com.xzll.common.pojo.request.TransferOwnerAO;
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
 * feat-group-permissions 批次5：transferOwner 群主转让（事务三写）。
 *
 * 仅群主可发起；不能转给自己；目标须在群。成功后 ownerId + 原群主 1→3 + 目标 →1，
 * 刷新双方角色缓存 + 广播。
 */
@ExtendWith(MockitoExtension.class)
class ImGroupServiceImplTransferOwnerTest {

    @Mock
    private ImGroupMapper imGroupMapper;
    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;
    @Mock
    private GroupMembersCacheService groupMembersCacheService;
    @Mock
    private GroupSystemMsgService groupSystemMsgService;

    @InjectMocks
    private ImGroupServiceImpl service;

    @Test
    void owner_transfer_succeeds() {
        when(imGroupMapper.selectOne(any())).thenReturn(group("owner"));
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member("vic", 3));
        when(imGroupMapper.updateById(any())).thenReturn(1);
        when(imGroupMemberMapper.update(any(), any())).thenReturn(1);
        when(imGroupMemberMapper.updateById(any())).thenReturn(1);

        boolean ok = service.transferOwner(req("owner", "vic"));

        assertTrue(ok);
        // 原群主 → 普通成员(3)，新群主(原目标) → 群主(1)，双方 mute 归零（群主不被禁言）
        verify(groupMembersCacheService).upsertMember("g1", "owner", 3, 0);
        verify(groupMembersCacheService).upsertMember("g1", "vic", 1, 0);
        verify(groupSystemMsgService).sendSystemMessage(eq("g1"), anyString());
    }

    @Test
    void nonOwner_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group("owner"));

        boolean ok = service.transferOwner(req("other", "vic"));

        assertFalse(ok);
        verify(imGroupMapper, never()).updateById(any());
        verify(groupMembersCacheService, never()).upsertMember(any(), any(), any(), any());
    }

    @Test
    void transferSelf_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group("owner"));

        boolean ok = service.transferOwner(req("owner", "owner"));

        assertFalse(ok);
        verify(imGroupMapper, never()).updateById(any());
    }

    @Test
    void targetNotInGroup_forbidden() {
        when(imGroupMapper.selectOne(any())).thenReturn(group("owner"));
        when(imGroupMemberMapper.selectOne(any())).thenReturn(null);

        boolean ok = service.transferOwner(req("owner", "vic"));

        assertFalse(ok);
        verify(imGroupMapper, never()).updateById(any());
    }

    private ImGroup group(String ownerId) {
        ImGroup g = new ImGroup();
        g.setGroupId("g1");
        g.setOwnerId(ownerId);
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

    private TransferOwnerAO req(String operatorId, String targetUserId) {
        TransferOwnerAO r = new TransferOwnerAO();
        r.setGroupId("g1");
        r.setOperatorId(operatorId);
        r.setTargetUserId(targetUserId);
        return r;
    }
}
