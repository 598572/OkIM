package com.xzll.social.service;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 社交模块Redis缓存服务
 */
public interface SocialCacheService {

    // ======================== GEO 操作 ========================

    /**
     * 添加用户位置到GEO
     */
    void addUserGeo(String userId, double longitude, double latitude);

    /**
     * 移除用户GEO位置
     */
    void removeUserGeo(String userId);

    /**
     * 查询附近的用户ID及距离
     * @return Map<userId, distance(km)>
     */
    Map<String, Double> getNearbyUserIds(double longitude, double latitude, double distanceKm, int limit);

    /**
     * 添加活动位置到GEO
     */
    void addActivityGeo(String activityId, double longitude, double latitude);

    /**
     * 移除活动GEO位置
     */
    void removeActivityGeo(String activityId);

    /**
     * 查询附近的活动ID及距离
     * @return Map<activityId, distance(km)>
     */
    Map<String, Double> getNearbyActivityIds(double longitude, double latitude, double distanceKm, int limit);

    // ======================== 点赞缓存 ========================

    /**
     * 判断用户是否已点赞
     */
    boolean isLiked(String postId, String userId);

    /**
     * 点赞（SADD）+ 标记dirty
     */
    boolean like(String postId, String userId);

    /**
     * 取消点赞（SREM）+ 标记dirty
     */
    boolean unlike(String postId, String userId);

    /**
     * 获取点赞数
     */
    long getLikeCount(String postId);

    /**
     * 获取待同步的脏数据postId列表（按时间排序）
     */
    List<String> getDirtyPostIds(int limit);

    /**
     * 从dirty ZSet移除已同步的postId
     */
    void removeDirty(String postId);

    // ======================== 帖子详情缓存 ========================

    /**
     * 获取缓存的帖子详情JSON
     */
    String getCachedPost(String postId);

    /**
     * 缓存帖子详情JSON
     */
    void setCachedPost(String postId, String json);

    /**
     * 删除帖子详情缓存
     */
    void removeCachedPost(String postId);

    // ======================== 热门动态 ========================

    /**
     * 获取热门帖子ID列表（按score倒序）
     */
    List<String> getHotPostIds(int start, int end);

    /**
     * 添加/更新热门帖子
     */
    void addHotPost(String postId, double score);

    /**
     * 移除热门帖子
     */
    void removeHotPost(String postId);

    // ======================== 推荐用户 ========================

    /**
     * 获取推荐用户ID列表（按score倒序）
     */
    List<String> getRecommendedUserIds(int start, int end);

    /**
     * 添加/更新推荐用户
     */
    void addRecommendedUser(String userId, double score);
}
