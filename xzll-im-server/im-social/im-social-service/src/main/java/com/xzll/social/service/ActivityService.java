package com.xzll.social.service;

import com.baomidou.mybatisplus.extension.service.IService;
import com.xzll.social.entity.mysql.SocialActivity;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 活动服务接口
 */
public interface ActivityService extends IService<SocialActivity> {

    /**
     * 创建活动
     *
     * @param activity 活动信息
     * @return 是否成功
     */
    boolean createActivity(SocialActivity activity);

    /**
     * 根据ID查询活动详情
     *
     * @param activityId 活动ID
     * @return 活动信息
     */
    SocialActivity getActivityById(String activityId);

    /**
     * 更新活动信息
     *
     * @param activity 活动信息
     * @return 是否成功
     */
    boolean updateActivity(SocialActivity activity);

    /**
     * 取消活动
     *
     * @param activityId 活动ID
     * @param operatorId 操作者ID
     * @return 是否成功
     */
    boolean cancelActivity(String activityId, String operatorId);

    /**
     * 查询活动列表（分页）
     *
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 活动列表
     */
    List<SocialActivity> getActivityList(int currentPage, int pageSize);

    /**
     * 报名参加活动
     *
     * @param activityId 活动ID
     * @param userId     用户ID
     * @return 是否成功
     */
    boolean joinActivity(String activityId, String userId);

    /**
     * 取消报名
     *
     * @param activityId 活动ID
     * @param userId     用户ID
     * @return 是否成功
     */
    boolean cancelJoin(String activityId, String userId);

    /**
     * 获取附近活动列表（基于Haversine距离过滤）
     */
    List<SocialActivity> getNearbyActivities(double longitude, double latitude, double distance, int currentPage, int pageSize);
}
