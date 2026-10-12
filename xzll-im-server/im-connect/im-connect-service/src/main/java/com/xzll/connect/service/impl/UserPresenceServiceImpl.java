package com.xzll.connect.service.impl;

import com.xzll.common.constant.ImConstant;
import com.xzll.common.grpc.GrpcMessageService;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.connect.cluster.mq.UserFriendCacheMqProvider;
import com.xzll.connect.service.UserPresenceService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RSet;
import org.redisson.client.codec.StringCodec;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CompletableFuture;

/**
 * 好友在线状态服务（CH7W-057，仿 GroupServerMemberServiceImpl）
 * 上线/下线钩子触发：读 Redis user:friends:{userId} 好友列表（im-business 维护，
 * 未命中发 MQ 重建），对每个好友经 gRPC 路由推送 PRESENCE_PUSH。
 */
@Slf4j
@Service
public class UserPresenceServiceImpl implements UserPresenceService {

    private static final String TAG = "[好友在线状态服务]_";
    private static final String USER_FRIENDS_CACHE_PREFIX = ImConstant.RedisKeyConstant.USER_FRIENDS_CACHE_PREFIX;

    @Resource
    private org.redisson.api.RedissonClient redissonClient;

    @Resource
    private GrpcMessageService grpcMessageService;

    @Resource
    private UserFriendCacheMqProvider userFriendCacheMqProvider;

    // ch08批D(P07)：替代 commonPool
    @Resource
    @org.springframework.beans.factory.annotation.Qualifier("connectAsyncExecutor")
    private org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor connectAsyncExecutor;

    @Override
    public void onUserOnline(String userId) {
        CompletableFuture.runAsync(() -> { // ch08批D(P07)：connectAsyncExecutor（原 commonPool）
            try {
                pushPresenceToFriends(userId, true);
            } catch (Exception e) {
                log.error("{}【用户上线】推送在线状态失败 - userId:{}", TAG, userId, e);
            }
        }, connectAsyncExecutor);
    }

    @Override
    public void onUserOffline(String userId) {
        CompletableFuture.runAsync(() -> {
            try {
                pushPresenceToFriends(userId, false);
            } catch (Exception e) {
                log.error("{}【用户下线】推送在线状态失败 - userId:{}", TAG, userId, e);
            }
        }, connectAsyncExecutor);
    }

    /**
     * 向好友推送在线状态（好友列表读缓存；未命中发 MQ 重建，快照刷新兜底）
     */
    private void pushPresenceToFriends(String userId, boolean online) {
        List<String> friendIds = getUserFriendIds(userId);
        if (friendIds.isEmpty()) {
            log.warn("{}【{}】好友列表缓存未命中，发送异步重建消息 - userId:{}",
                    TAG, online ? "用户上线" : "用户下线", userId);
            userFriendCacheMqProvider.sendCacheRebuildMessage(userId,
                    online ? "ONLINE_CACHE_MISS" : "OFFLINE_CACHE_MISS");
            return;
        }
        log.info("{}【{}】向 {} 个好友推送在线状态 - userId:{}",
                TAG, online ? "用户上线" : "用户下线", friendIds.size(), userId);

        long fromUid;
        try {
            fromUid = ProtoConverterUtil.snowflakeStringToLong(userId);
        } catch (Exception e) {
            log.error("{}用户ID转换失败，跳过推送 - userId:{}", TAG, userId, e);
            return;
        }
        long now = System.currentTimeMillis();

        for (String friendId : friendIds) {
            try {
                com.xzll.grpc.PresencePush push = com.xzll.grpc.PresencePush.newBuilder()
                        .setToUserId(ProtoConverterUtil.snowflakeStringToLong(friendId))
                        .setFromUserId(fromUid)
                        .setOnline(online)
                        .setTime(now)
                        .build();
                // gRPC 路由到好友所在 im-connect 节点，异步推送（失败仅记日志，下一事件/快照兜底）
                grpcMessageService.pushPresence(push).whenComplete((ok, err) -> {
                    if (err != null || !Boolean.TRUE.equals(ok)) {
                        log.warn("{}推送好友在线状态失败 - friendId:{}, fromUserId:{}, online:{}",
                                TAG, friendId, userId, online);
                    }
                });
            } catch (Exception e) {
                log.warn("{}构造/推送在线状态异常 - friendId:{}, err:{}", TAG, friendId, e.getMessage());
            }
        }
    }

    /**
     * 读 Redis 好友缓存（user:friends:{userId}，RSet 结构，im-business 维护）
     */
    private List<String> getUserFriendIds(String userId) {
        String cacheKey = USER_FRIENDS_CACHE_PREFIX + userId;
        try {
            RSet<String> set = redissonClient.getSet(cacheKey, StringCodec.INSTANCE);
            Collection<String> cachedFriends = set.readAll();
            if (cachedFriends != null && !cachedFriends.isEmpty()) {
                log.debug("{}好友列表缓存命中 - userId:{}, count:{}", TAG, userId, cachedFriends.size());
                return new ArrayList<>(cachedFriends);
            }
        } catch (Exception e) {
            log.warn("{}查询好友列表缓存失败 - userId:{}", TAG, userId, e);
        }
        return Collections.emptyList();
    }
}
