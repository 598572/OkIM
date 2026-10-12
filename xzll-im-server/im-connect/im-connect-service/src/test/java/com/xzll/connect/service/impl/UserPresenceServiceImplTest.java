package com.xzll.connect.service.impl;

import com.xzll.common.grpc.GrpcMessageService;
import com.xzll.connect.cluster.mq.UserFriendCacheMqProvider;
import com.xzll.connect.service.UserPresenceService;
import com.xzll.grpc.PresencePush;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RSet;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;
import java.util.concurrent.CompletableFuture;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.timeout;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 好友在线状态推送单测（CH7W-057，R1/R5 验收）
 * 纯 Mockito：无 Spring 上下文，反射注入 mock，钉「上线/下线 → 读好友缓存 → pushPresence」核心逻辑。
 */
@ExtendWith(MockitoExtension.class)
@org.mockito.junit.jupiter.MockitoSettings(strictness = org.mockito.quality.Strictness.LENIENT)
public class UserPresenceServiceImplTest {

    private static final String USER_ID = "9000000001";
    private static final String FRIEND_ID = "9000000002";

    @Mock
    private RedissonClient redissonClient;

    @Mock
    private GrpcMessageService grpcMessageService;

    @Mock
    private UserFriendCacheMqProvider userFriendCacheMqProvider;

    @Mock
    private RSet<Object> friendSet;

    @Mock
    private org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor connectAsyncExecutor;

    private UserPresenceService userPresenceService;

    @BeforeEach
    void setUp() {
        userPresenceService = new UserPresenceServiceImpl();
        ReflectionTestUtils.setField(userPresenceService, "redissonClient", redissonClient);
        ReflectionTestUtils.setField(userPresenceService, "grpcMessageService", grpcMessageService);
        ReflectionTestUtils.setField(userPresenceService, "userFriendCacheMqProvider", userFriendCacheMqProvider);
        // ch08批D(P07)：新增异步池依赖——测试内直接同步执行（传 directExecutor 语义）
        org.mockito.Mockito.doAnswer(inv -> {
            ((Runnable) inv.getArgument(0)).run();
            return null;
        }).when(connectAsyncExecutor).execute(org.mockito.ArgumentMatchers.any(Runnable.class));
        ReflectionTestUtils.setField(userPresenceService, "connectAsyncExecutor", connectAsyncExecutor);
        when(redissonClient.getSet("user:friends:" + USER_ID, StringCodec.INSTANCE)).thenReturn(friendSet);
        when(grpcMessageService.pushPresence(any()))
                .thenReturn(CompletableFuture.completedFuture(true));
    }

    @Test
    void 上线时向好友推送online_true() {
        java.util.Set<Object> friends = java.util.Collections.<Object>singleton(FRIEND_ID);
        org.mockito.Mockito.doReturn(friends).when(friendSet).readAll();

        userPresenceService.onUserOnline(USER_ID);

        ArgumentCaptor<PresencePush> captor = ArgumentCaptor.forClass(PresencePush.class);
        verify(grpcMessageService, timeout(3000)).pushPresence(captor.capture());
        PresencePush push = captor.getValue();
        assertEquals(FRIEND_ID, String.valueOf(push.getToUserId()), "推送目标必须是好友");
        assertEquals(USER_ID, String.valueOf(push.getFromUserId()), "状态变更人正确");
        assertTrue(push.getOnline(), "上线必须推送 online=true");
    }

    @Test
    void 下线时向好友推送online_false() {
        java.util.Set<Object> friends = java.util.Collections.<Object>singleton(FRIEND_ID);
        org.mockito.Mockito.doReturn(friends).when(friendSet).readAll();

        userPresenceService.onUserOffline(USER_ID);

        ArgumentCaptor<PresencePush> captor = ArgumentCaptor.forClass(PresencePush.class);
        verify(grpcMessageService, timeout(3000)).pushPresence(captor.capture());
        PresencePush push = captor.getValue();
        assertEquals(FRIEND_ID, String.valueOf(push.getToUserId()));
        assertTrue(!push.getOnline(), "下线必须推送 online=false");
    }

    @Test
    void 好友缓存未命中时发送MQ重建消息() {
        org.mockito.Mockito.doReturn(java.util.Collections.<Object>emptySet()).when(friendSet).readAll();

        userPresenceService.onUserOnline(USER_ID);

        verify(userFriendCacheMqProvider, timeout(3000))
                .sendCacheRebuildMessage(USER_ID, "ONLINE_CACHE_MISS");
    }
}
