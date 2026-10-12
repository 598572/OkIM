package com.xzll.social.service;

import com.xzll.social.entity.mysql.UserProfileExt;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 发现服务接口
 */
public interface DiscoveryService {

    /**
     * 查询附近的人
     *
     * @param userId      当前用户ID
     * @param longitude   经度
     * @param latitude    纬度
     * @param distance    距离（单位：公里）
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 附近用户列表
     */
    List<UserProfileExt> getNearbyUsers(String userId, double longitude, double latitude, double distance, int currentPage, int pageSize);

    /**
     * 获取推荐用户
     *
     * @param userId      当前用户ID
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 推荐用户列表
     */
    List<UserProfileExt> getRecommendedUsers(String userId, int currentPage, int pageSize);

    /**
     * 更新用户位置信息
     *
     * @param userId    用户ID
     * @param longitude 经度
     * @param latitude  纬度
     * @return 是否成功
     */
    boolean updateUserLocation(String userId, double longitude, double latitude);
}
