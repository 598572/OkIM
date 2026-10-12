package com.xzll.connect.service.impl;

import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.service.GroupServerMemberService;
import com.xzll.connect.service.UserPresenceService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * ch08批B3(R10)：断连清理原子守卫——Lua 返回 0（新连接已接管）时，
 * 必须跳过 Redis 清理后续的下线广播（群分片移除/好友下线推送）。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class UserStatusManagerGuardTest {

    @Mock
    private RedissonUtils redissonUtils;

    @Mock
    private GroupServerMemberService groupServerMemberService;

    @Mock
    private UserPresenceService userPresenceService;

    @InjectMocks
    private UserStatusManagerServiceImpl service;

    @BeforeEach
    void setUp() throws Exception {
        service.afterPropertiesSet();
    }

    @Test
    void guardRejected_skipsOfflineBroadcast() {
        when(redissonUtils.executeLuaScriptAsLong(anyString(), any(), eq("u1"), eq("ch-old")))
            .thenReturn(0L);

        service.userDisconnectAfter("u1", "ch-old");

        verify(groupServerMemberService, never()).onUserOffline("u1");
        verify(userPresenceService, never()).onUserOffline("u1");
    }

    @Test
    void guardAccepted_runsOfflineBroadcast() {
        when(redissonUtils.executeLuaScriptAsLong(anyString(), any(), eq("u1"), eq("ch-old")))
            .thenReturn(1L);

        service.userDisconnectAfter("u1", "ch-old");

        verify(groupServerMemberService).onUserOffline("u1");
        verify(userPresenceService).onUserOffline("u1");
    }

    @Test
    void forceCleanup_nullChannelId_runsOfflineBroadcast() {
        when(redissonUtils.executeLuaScriptAsLong(anyString(), any(), eq("u1"), eq("")))
            .thenReturn(1L);

        service.userDisconnectAfter("u1", null);

        verify(groupServerMemberService).onUserOffline("u1");
    }
}
