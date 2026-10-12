package com.xzll.business.service.impl;

import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupMembersCacheService;
import com.xzll.business.service.GroupSystemMsgService;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RedissonClient;

import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-permissions 批次3：muteMember 单人禁言权限矩阵。
 *
 * 矩阵：群主(1)可禁言除自己/群主外；管理员(2)仅禁言普通成员(3)；普通成员(3)✗。
 * 成功后落 mute_flag + 刷新角色缓存(role:mute) + 广播系统消息。
 */
@ExtendWith(MockitoExtension.class)
class GroupMemberServiceImplMuteTest {

    @Mock
    private ImGroupMemberMapper groupMemberMapper;
    @Mock
    private RedissonUtils redissonUtils;
    @Mock
    private RedissonClient redissonClient;
    @Mock
    private GroupMembersCacheService groupMembersCacheService;
    @Mock
    private GroupSystemMsgService groupSystemMsgService;

    @InjectMocks
    private GroupMemberServiceImpl service;

    @Test
    void owner_mutesNormal_succeeds() {
        when(groupMemberMapper.selectOne(any())).thenReturn(member("owner", 1), member("vic", 3));
        when(groupMemberMapper.update(any(), any())).thenReturn(1);

        service.muteMember("g1", "vic", 1, "owner");

        verify(groupMemberMapper).update(any(), any());
        verify(groupMembersCacheService).upsertMember("g1", "vic", 3, 1);
        verify(groupSystemMsgService).sendSystemMessage(eq("g1"), anyString());
    }

    @Test
    void admin_mutesNormal_succeeds() {
        when(groupMemberMapper.selectOne(any())).thenReturn(member("adm", 2), member("vic", 3));
        when(groupMemberMapper.update(any(), any())).thenReturn(1);

        service.muteMember("g1", "vic", 1, "adm");

        verify(groupMemberMapper).update(any(), any());
        verify(groupMembersCacheService).upsertMember("g1", "vic", 3, 1);
    }

    @Test
    void admin_mutesAdmin_forbidden() {
        when(groupMemberMapper.selectOne(any())).thenReturn(member("adm", 2), member("adm2", 2));

        assertThrows(RuntimeException.class,
                () -> service.muteMember("g1", "adm2", 1, "adm"));
        verify(groupMemberMapper, never()).update(any(), any());
        verify(groupMembersCacheService, never()).upsertMember(any(), any(), any(), any());
    }

    @Test
    void muteSelf_forbidden() {
        when(groupMemberMapper.selectOne(any())).thenReturn(member("owner", 1));

        assertThrows(RuntimeException.class,
                () -> service.muteMember("g1", "owner", 1, "owner"));
        verify(groupMemberMapper, never()).update(any(), any());
    }

    @Test
    void muteOwner_forbidden() {
        when(groupMemberMapper.selectOne(any())).thenReturn(member("adm", 2), member("owner", 1));

        assertThrows(RuntimeException.class,
                () -> service.muteMember("g1", "owner", 1, "adm"));
        verify(groupMemberMapper, never()).update(any(), any());
    }

    @Test
    void plainMember_forbidden() {
        when(groupMemberMapper.selectOne(any())).thenReturn(member("u", 3));

        assertThrows(RuntimeException.class,
                () -> service.muteMember("g1", "vic", 1, "u"));
        verify(groupMemberMapper, never()).update(any(), any());
    }

    private ImGroupMember member(String userId, int role) {
        ImGroupMember m = new ImGroupMember();
        m.setGroupId("g1");
        m.setUserId(userId);
        m.setMemberRole(role);
        m.setMuteFlag(0);
        return m;
    }
}
