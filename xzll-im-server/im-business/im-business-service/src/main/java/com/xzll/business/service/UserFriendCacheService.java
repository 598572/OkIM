package com.xzll.business.service;

import java.util.List;

/**
 * 用户好友缓存服务（CH7W-057）
 * user:friends:{userId} Redis SET 维护：重建/加好友/删好友。
 */
public interface UserFriendCacheService {

    /**
     * 从数据库重建好友缓存（user:friends:{userId}）
     */
    List<String> refreshUserFriendsCache(String userId);

    /**
     * 加好友后双向写入缓存
     */
    void addFriendToCache(String userId, String friendId);

    /**
     * 删好友后双向移除缓存
     */
    void removeFriendFromCache(String userId, String friendId);
}
