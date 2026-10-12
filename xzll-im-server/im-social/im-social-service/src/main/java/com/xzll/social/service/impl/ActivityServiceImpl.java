package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.baomidou.mybatisplus.extension.service.impl.ServiceImpl;
import com.xzll.social.entity.mysql.SocialActivity;
import com.xzll.social.entity.mysql.SocialActivityMember;
import com.xzll.social.mapper.SocialActivityMapper;
import com.xzll.social.mapper.SocialActivityMemberMapper;
import com.xzll.social.service.ActivityService;
import com.xzll.social.service.SocialCacheService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 活动服务实现
 */
@Service
@Slf4j
public class ActivityServiceImpl extends ServiceImpl<SocialActivityMapper, SocialActivity> implements ActivityService {

    @Resource
    private SocialActivityMapper socialActivityMapper;

    @Resource
    private SocialActivityMemberMapper socialActivityMemberMapper;

    @Resource
    private SocialCacheService socialCacheService;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean createActivity(SocialActivity activity) {
        log.info("创建活动_入参: {}", JSONUtil.toJsonStr(activity));
        try {
            activity.setId(null);
            int result = socialActivityMapper.insert(activity);
            if (result > 0 && activity.getLongitude() != null && activity.getLatitude() != null) {
                socialCacheService.addActivityGeo(
                        String.valueOf(activity.getId()),
                        activity.getLongitude().doubleValue(),
                        activity.getLatitude().doubleValue()
                );
            }
            log.info("创建活动_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("创建活动失败", e);
            return false;
        }
    }

    @Override
    public SocialActivity getActivityById(String activityId) {
        log.info("查询活动详情_activityId: {}", activityId);
        try {
            return socialActivityMapper.selectById(Long.parseLong(activityId));
        } catch (Exception e) {
            log.error("查询活动详情失败", e);
            return null;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean updateActivity(SocialActivity activity) {
        log.info("更新活动_入参: {}", JSONUtil.toJsonStr(activity));
        try {
            int result = socialActivityMapper.updateById(activity);
            // 更新GEO位置
            if (result > 0 && activity.getLongitude() != null && activity.getLatitude() != null) {
                socialCacheService.addActivityGeo(
                        String.valueOf(activity.getId()),
                        activity.getLongitude().doubleValue(),
                        activity.getLatitude().doubleValue()
                );
            }
            log.info("更新活动_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("更新活动失败", e);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean cancelActivity(String activityId, String operatorId) {
        log.info("取消活动_activityId: {}, operatorId: {}", activityId, operatorId);
        try {
            SocialActivity activity = socialActivityMapper.selectById(Long.parseLong(activityId));
            if (activity == null) {
                log.warn("活动不存在: {}", activityId);
                return false;
            }
            activity.setStatus(2); // 2-已取消
            int result = socialActivityMapper.updateById(activity);
            // 从GEO中移除
            if (result > 0) {
                socialCacheService.removeActivityGeo(activityId);
            }
            log.info("取消活动_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("取消活动失败", e);
            return false;
        }
    }

    @Override
    public List<SocialActivity> getActivityList(int currentPage, int pageSize) {
        log.info("查询活动列表_currentPage: {}, pageSize: {}", currentPage, pageSize);
        try {
            LambdaQueryWrapper<SocialActivity> wrapper = Wrappers.lambdaQuery(SocialActivity.class)
                    .orderByDesc(SocialActivity::getCreatedAt);
            Page<SocialActivity> page = new Page<>(currentPage, pageSize);
            return socialActivityMapper.selectPage(page, wrapper).getRecords();
        } catch (Exception e) {
            log.error("查询活动列表失败", e);
            return List.of();
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean joinActivity(String activityId, String userId) {
        log.info("报名参加活动_activityId: {}, userId: {}", activityId, userId);
        try {
            SocialActivityMember member = new SocialActivityMember();
            member.setId(null);
            member.setActivityId(Long.parseLong(activityId));
            member.setUserId(Long.parseLong(userId));
            member.setStatus(1); // 1-已报名
            int result = socialActivityMemberMapper.insert(member);
            log.info("报名参加活动_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("报名参加活动失败", e);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean cancelJoin(String activityId, String userId) {
        log.info("取消报名_activityId: {}, userId: {}", activityId, userId);
        try {
            LambdaQueryWrapper<SocialActivityMember> wrapper = Wrappers.lambdaQuery(SocialActivityMember.class)
                    .eq(SocialActivityMember::getActivityId, Long.parseLong(activityId))
                    .eq(SocialActivityMember::getUserId, Long.parseLong(userId));
            int result = socialActivityMemberMapper.delete(wrapper);
            log.info("取消报名_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("取消报名失败", e);
            return false;
        }
    }

    @Override
    public List<SocialActivity> getNearbyActivities(double longitude, double latitude, double distance, int currentPage, int pageSize) {
        log.info("查询附近活动_longitude: {}, latitude: {}, distance: {}km, currentPage: {}, pageSize: {}", longitude, latitude, distance, currentPage, pageSize);
        try {
            // 优先从Redis GEO查询
            Map<String, Double> nearbyMap = socialCacheService.getNearbyActivityIds(longitude, latitude, distance, 200);
            if (!nearbyMap.isEmpty()) {
                List<String> allIds = new ArrayList<>(nearbyMap.keySet());
                int fromIndex = (currentPage - 1) * pageSize;
                if (fromIndex >= allIds.size()) {
                    return List.of();
                }
                int toIndex = Math.min(fromIndex + pageSize, allIds.size());
                List<String> pageIds = allIds.subList(fromIndex, toIndex);

                List<SocialActivity> activities = socialActivityMapper.selectBatchIds(
                        pageIds.stream().map(Long::parseLong).toList()
                );
                // 保持GEO返回的顺序
                Map<String, SocialActivity> actMap = new java.util.HashMap<>();
                for (SocialActivity a : activities) {
                    actMap.put(String.valueOf(a.getId()), a);
                }
                List<SocialActivity> ordered = new ArrayList<>();
                for (String id : pageIds) {
                    SocialActivity a = actMap.get(id);
                    if (a != null) ordered.add(a);
                }
                return ordered;
            }
        } catch (Exception e) {
            log.warn("【社交缓存】Redis GEO查询附近活动失败，降级到MySQL", e);
        }

        // fallback: 原MySQL Haversine查询
        return getNearbyActivitiesFromDB(longitude, latitude, distance, currentPage, pageSize);
    }

    private List<SocialActivity> getNearbyActivitiesFromDB(double longitude, double latitude, double distance, int currentPage, int pageSize) {
        LambdaQueryWrapper<SocialActivity> wrapper = Wrappers.lambdaQuery(SocialActivity.class)
                .eq(SocialActivity::getStatus, 1)
                .isNotNull(SocialActivity::getLongitude)
                .isNotNull(SocialActivity::getLatitude)
                .apply(
                    "6371 * acos(least(1, cos(radians({0})) * cos(radians(latitude)) * cos(radians(longitude) - radians({1})) + sin(radians({0})) * sin(radians(latitude)))) <= {2}",
                    latitude, longitude, distance
                )
                .orderByDesc(SocialActivity::getCreatedAt);
        Page<SocialActivity> page = new Page<>(currentPage, pageSize);
        return socialActivityMapper.selectPage(page, wrapper).getRecords();
    }
}
