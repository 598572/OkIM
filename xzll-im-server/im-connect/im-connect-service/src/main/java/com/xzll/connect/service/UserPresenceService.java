package com.xzll.connect.service;

/**
 * 好友在线状态服务（CH7W-057）
 * 用户上线/下线时向好友推送 PRESENCE_PUSH，好友列表读 Redis user:friends: 缓存。
 */
public interface UserPresenceService {

    /**
     * 用户上线：向所有在线好友推送 online=true
     */
    void onUserOnline(String userId);

    /**
     * 用户下线：向所有在线好友推送 online=false
     */
    void onUserOffline(String userId);
}
