package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.service.UserFriendCacheService;
import com.xzll.common.constant.ImConstant;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RSet;
import org.redisson.client.codec.StringCodec;
import org.redisson.api.RedissonClient;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.TimeUnit;
import java.util.stream.Collectors;

/**
 * 用户好友缓存服务实现（CH7W-057，仿 UserGroupCacheServiceImpl）
 * user:friends:{userId} 用 RSet 存储好友 ID；im-connect 上下线时读取并推送 PRESENCE_PUSH。
 */
@Slf4j
@Service
public class UserFriendCacheServiceImpl implements UserFriendCacheService {

    private static final String TAG = "[用户好友缓存服务]_";
    private static final String USER_FRIENDS_KEY_PREFIX = ImConstant.RedisKeyConstant.USER_FRIENDS_CACHE_PREFIX;
    private static final long CACHE_TTL_SECONDS = 24 * 60 * 60L;

    @Resource
    private ImFriendRelationMapper friendRelationMapper;

    @Resource
    private RedissonClient redissonClient;

    @Override
    public List<String> refreshUserFriendsCache(String userId) {
        try {
            List<ImFriendRelation> relations = friendRelationMapper.selectList(
                    new LambdaQueryWrapper<ImFriendRelation>()
                            .eq(ImFriendRelation::getUserId, userId)
                            .eq(ImFriendRelation::getDelFlag, false));

            if (relations == null || relations.isEmpty()) {
                log.debug("{}刷新好友缓存 - 用户无好友 - userId:{}", TAG, userId);
                return new ArrayList<>();
            }

            List<String> friendIds = relations.stream()
                    .map(ImFriendRelation::getFriendId)
                    .collect(Collectors.toList());

            String key = USER_FRIENDS_KEY_PREFIX + userId;
            RSet<String> set = redissonClient.getSet(key, StringCodec.INSTANCE);
            set.delete();
            set.addAll(friendIds);
            set.expire(CACHE_TTL_SECONDS, TimeUnit.SECONDS);

            log.debug("{}刷新好友缓存成功 - userId:{}, count:{}", TAG, userId, friendIds.size());
            return friendIds;
        } catch (Exception e) {
            log.error("{}刷新好友缓存失败 - userId:{}", TAG, userId, e);
            return new ArrayList<>();
        }
    }

    @Override
    public void addFriendToCache(String userId, String friendId) {
        try {
            addOne(userId, friendId);
            addOne(friendId, userId);
            log.debug("{}好友关系写入缓存 - {} <-> {}", TAG, userId, friendId);
        } catch (Exception e) {
            log.error("{}好友关系写入缓存失败 - {} <-> {}", TAG, userId, friendId, e);
        }
    }

    @Override
    public void removeFriendFromCache(String userId, String friendId) {
        try {
            removeOne(userId, friendId);
            removeOne(friendId, userId);
            log.debug("{}好友关系移除缓存 - {} <-> {}", TAG, userId, friendId);
        } catch (Exception e) {
            log.error("{}好友关系移除缓存失败 - {} <-> {}", TAG, userId, friendId, e);
        }
    }

    private void addOne(String userId, String friendId) {
        RSet<String> set = redissonClient.getSet(USER_FRIENDS_KEY_PREFIX + userId, StringCodec.INSTANCE);
        set.add(friendId);
        set.expire(CACHE_TTL_SECONDS, TimeUnit.SECONDS);
    }

    private void removeOne(String userId, String friendId) {
        RSet<String> set = redissonClient.getSet(USER_FRIENDS_KEY_PREFIX + userId, StringCodec.INSTANCE);
        set.remove(friendId);
    }
}
