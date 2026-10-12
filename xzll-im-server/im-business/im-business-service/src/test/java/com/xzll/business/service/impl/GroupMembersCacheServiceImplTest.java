package com.xzll.business.service.impl;

import com.xzll.business.service.GroupMembersCacheService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RMap;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-permissions 1.1 地基：group:members:{groupId} 缓存写入契约。
 *
 * 钉死：正确的 Redis key、经 GroupMemberRole 转换的角色 value、成员移除与整群清除。
 * 这是撤回他人 bug 的修复核心——缓存必须被正确写入，im-connect 的 getGroupRole 才能命中。
 */
@ExtendWith(MockitoExtension.class)
class GroupMembersCacheServiceImplTest {

    private static final String GROUP_ID = "g123";
    private static final String CACHE_KEY = "group:members:" + GROUP_ID;

    @Mock
    private RedissonClient redissonClient;

    @Mock
    private RMap<String, String> rMap;

    @InjectMocks
    private GroupMembersCacheServiceImpl service;

    @Test
    void upsertMember_writesCorrectKeyAndRoleValue() {
        when(redissonClient.<String, String>getMap(eq(CACHE_KEY), eq(StringCodec.INSTANCE))).thenReturn(rMap);

        service.upsertMember(GROUP_ID, "u1", 2); // 管理员

        verify(redissonClient).<String, String>getMap(eq(CACHE_KEY), eq(StringCodec.INSTANCE));
        verify(rMap).put("u1", "admin:0");
        verify(rMap).expire(anyLong(), eq(TimeUnit.SECONDS));
    }

    @Test
    void upsertMembers_writesAllMembersWithCodecValues() {
        when(redissonClient.<String, String>getMap(eq(CACHE_KEY), eq(StringCodec.INSTANCE))).thenReturn(rMap);

        Map<String, Integer> userIdToRole = new HashMap<>();
        userIdToRole.put("owner", 1);
        userIdToRole.put("admin", 2);
        userIdToRole.put("member", 3);

        service.upsertMembers(GROUP_ID, userIdToRole);

        ArgumentCaptor<Map<String, String>> captor = ArgumentCaptor.forClass(Map.class);
        verify(rMap).putAll(captor.capture());
        Map<String, String> written = captor.getValue();
        assertEquals("owner:0", written.get("owner"));
        assertEquals("admin:0", written.get("admin"));
        assertEquals("member:0", written.get("member"));
        verify(rMap).expire(anyLong(), eq(TimeUnit.SECONDS));
    }

    @Test
    void upsertMembers_nullOrEmptyMap_isNoop() {
        // 空映射不应触发 Redis 写入
        service.upsertMembers(GROUP_ID, new HashMap<>());
        verify(rMap, org.mockito.Mockito.never()).putAll(org.mockito.ArgumentMatchers.anyMap());
    }

    @Test
    void removeMembers_removesEachField() {
        when(redissonClient.<String, String>getMap(eq(CACHE_KEY), eq(StringCodec.INSTANCE))).thenReturn(rMap);

        service.removeMembers(GROUP_ID, List.of("u1", "u2"));

        verify(rMap).fastRemove("u1", "u2");
    }

    @Test
    void dissolveGroup_deletesTheHash() {
        when(redissonClient.<String, String>getMap(eq(CACHE_KEY), eq(StringCodec.INSTANCE))).thenReturn(rMap);

        service.dissolveGroup(GROUP_ID);

        verify(rMap).delete();
    }
}
