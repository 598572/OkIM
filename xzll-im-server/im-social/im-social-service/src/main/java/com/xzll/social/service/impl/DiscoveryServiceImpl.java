package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.social.entity.mysql.UserProfileExt;
import com.xzll.social.mapper.ImUserMapper;
import com.xzll.social.mapper.UserProfileExtMapper;
import com.xzll.social.service.DiscoveryService;
import com.xzll.social.service.SocialCacheService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 发现服务实现
 */
@Service
@Slf4j
public class DiscoveryServiceImpl implements DiscoveryService {

    /**
     * 附近的人位置档案有效期（小时）：超过该时长未上报位置，视为过期档案
     * （微信式 TTL——昨天上报的位置不该再出现在今天的附近列表里）。
     */
    private static final int NEARBY_ACTIVE_HOURS = 24;

    @Resource
    private UserProfileExtMapper userProfileExtMapper;

    @Resource
    private SocialCacheService socialCacheService;

    @Resource
    private ImUserMapper imUserMapper;

    @Override
    public List<UserProfileExt> getNearbyUsers(String userId, double longitude, double latitude, double distance, int currentPage, int pageSize) {
        log.info("查询附近的人_userId: {}, longitude: {}, latitude: {}, distance: {}km", userId, longitude, latitude, distance);
        try {
            // 优先从Redis GEO查询
            Map<String, Double> nearbyMap = socialCacheService.getNearbyUserIds(longitude, latitude, distance, 200);
            if (!nearbyMap.isEmpty()) {
                // 过滤掉自己
                nearbyMap.remove(userId);
                // 分页：手动截取
                List<String> allIds = new ArrayList<>(nearbyMap.keySet());
                int fromIndex = (currentPage - 1) * pageSize;
                if (fromIndex >= allIds.size()) {
                    return List.of();
                }
                int toIndex = Math.min(fromIndex + pageSize, allIds.size());
                List<String> pageIds = allIds.subList(fromIndex, toIndex);

                // 批量查DB（主键查询，极快）
                List<UserProfileExt> users = userProfileExtMapper.selectBatchIds(
                        pageIds.stream().map(Long::parseLong).toList()
                );
                // 设置distance
                for (UserProfileExt user : users) {
                    Double dist = nearbyMap.get(String.valueOf(user.getUserId()));
                    if (dist != null) {
                        user.setDistance(dist);
                    }
                }
                // 按距离排序
                users.sort((a, b) -> {
                    double da = a.getDistance() != null ? a.getDistance() : Double.MAX_VALUE;
                    double db = b.getDistance() != null ? b.getDistance() : Double.MAX_VALUE;
                    return Double.compare(da, db);
                });
                // 过滤过期位置档案：超过 24h 未上报位置的成员不再出现在附近列表
                LocalDateTime activeAfter = LocalDateTime.now().minusHours(NEARBY_ACTIVE_HOURS);
                users.removeIf(u -> u.getLastActiveAt() == null || u.getLastActiveAt().isBefore(activeAfter));
                fillUserProfile(users);
                return users;
            }
        } catch (Exception e) {
            log.warn("【社交缓存】Redis GEO查询附近用户失败，降级到MySQL", e);
        }

        // fallback: 原MySQL Haversine查询
        List<UserProfileExt> users = getNearbyUsersFromDB(userId, longitude, latitude, distance, currentPage, pageSize);
        fillUserProfile(users);
        return users;
    }

    /**
     * 批量填充附近用户昵称/头像（im_user 表：user_id 关联 user_profile_ext.user_id）
     */
    private void fillUserProfile(List<UserProfileExt> users) {
        if (users == null || users.isEmpty()) {
            return;
        }
        List<String> userBizIds = users.stream()
                .map(user -> String.valueOf(user.getUserId()))
                .collect(Collectors.toList());
        List<ImUserDO> userDos = imUserMapper.selectList(
                Wrappers.lambdaQuery(ImUserDO.class).in(ImUserDO::getUserId, userBizIds));
        Map<String, ImUserDO> userMap = userDos.stream()
                .collect(Collectors.toMap(ImUserDO::getUserId, user -> user));
        for (UserProfileExt user : users) {
            ImUserDO imUser = userMap.get(String.valueOf(user.getUserId()));
            if (imUser == null) {
                continue;
            }
            user.setNickname(StringUtils.hasText(imUser.getUserFullName()) ? imUser.getUserFullName() : imUser.getUserName());
            user.setAvatar(imUser.getHeadImage());
        }
    }

    private List<UserProfileExt> getNearbyUsersFromDB(String userId, double longitude, double latitude, double distance, int currentPage, int pageSize) {
        LambdaQueryWrapper<UserProfileExt> wrapper = Wrappers.lambdaQuery(UserProfileExt.class)
                .ne(UserProfileExt::getUserId, Long.parseLong(userId))
                .isNotNull(UserProfileExt::getLongitude)
                .isNotNull(UserProfileExt::getLatitude)
                // MySQL 中 NULL 与 now-24h 比较恒 FALSE，天然排除未上报过位置的行
                .gt(UserProfileExt::getLastActiveAt, LocalDateTime.now().minusHours(NEARBY_ACTIVE_HOURS))
                .apply(
                    "6371 * acos(least(1, cos(radians({0})) * cos(radians(latitude)) * cos(radians(longitude) - radians({1})) + sin(radians({0})) * sin(radians(latitude)))) <= {2}",
                    latitude, longitude, distance
                );

        Page<UserProfileExt> page = new Page<>(currentPage, pageSize);
        List<UserProfileExt> users = userProfileExtMapper.selectPage(page, wrapper).getRecords();

        for (UserProfileExt user : users) {
            double dist = calculateDistance(latitude, longitude,
                    user.getLatitude().doubleValue(), user.getLongitude().doubleValue());
            user.setDistance(Math.round(dist * 10.0) / 10.0);
        }
        return users;
    }

    @Override
    public List<UserProfileExt> getRecommendedUsers(String userId, int currentPage, int pageSize) {
        log.info("获取推荐用户_userId: {}, currentPage: {}, pageSize: {}", userId, currentPage, pageSize);
        try {
            List<String> cachedIds = socialCacheService.getRecommendedUserIds(0, 200);
            if (!cachedIds.isEmpty()) {
                cachedIds = new ArrayList<>(cachedIds);
                cachedIds.remove(userId);
                int fromIndex = (currentPage - 1) * pageSize;
                if (fromIndex >= cachedIds.size()) {
                    return List.of();
                }
                int toIndex = Math.min(fromIndex + pageSize, cachedIds.size());
                List<String> pageIds = cachedIds.subList(fromIndex, toIndex);

                List<UserProfileExt> users = userProfileExtMapper.selectBatchIds(
                        pageIds.stream().map(Long::parseLong).toList()
                );
                // 保持ZSet顺序
                Map<String, UserProfileExt> userMap = new java.util.HashMap<>();
                for (UserProfileExt u : users) {
                    userMap.put(String.valueOf(u.getUserId()), u);
                }
                List<UserProfileExt> ordered = new ArrayList<>();
                for (String id : pageIds) {
                    UserProfileExt u = userMap.get(id);
                    if (u != null) ordered.add(u);
                }
                return ordered;
            }
        } catch (Exception e) {
            log.warn("【社交缓存】Redis推荐用户查询失败，降级到MySQL", e);
        }

        // fallback
        LambdaQueryWrapper<UserProfileExt> wrapper = Wrappers.lambdaQuery(UserProfileExt.class)
                .ne(UserProfileExt::getUserId, Long.parseLong(userId))
                .orderByDesc(UserProfileExt::getLastActiveAt)
                .orderByDesc(UserProfileExt::getUpdatedAt);
        Page<UserProfileExt> page = new Page<>(currentPage, pageSize);
        return userProfileExtMapper.selectPage(page, wrapper).getRecords();
    }

    @Override
    public boolean updateUserLocation(String userId, double longitude, double latitude) {
        log.info("更新用户位置_userId: {}, longitude: {}, latitude: {}", userId, longitude, latitude);
        try {
            LambdaQueryWrapper<UserProfileExt> wrapper = Wrappers.lambdaQuery(UserProfileExt.class)
                    .eq(UserProfileExt::getUserId, Long.parseLong(userId));
            UserProfileExt profileExt = userProfileExtMapper.selectOne(wrapper);

            if (profileExt != null) {
                profileExt.setLongitude(BigDecimal.valueOf(longitude));
                profileExt.setLatitude(BigDecimal.valueOf(latitude));
                profileExt.setLastActiveAt(LocalDateTime.now());
                userProfileExtMapper.updateById(profileExt);
            } else {
                profileExt = new UserProfileExt();
                profileExt.setUserId(Long.parseLong(userId));
                profileExt.setLongitude(BigDecimal.valueOf(longitude));
                profileExt.setLatitude(BigDecimal.valueOf(latitude));
                profileExt.setLastActiveAt(LocalDateTime.now());
                userProfileExtMapper.insert(profileExt);
            }

            // 同步更新Redis GEO
            socialCacheService.addUserGeo(userId, longitude, latitude);
            // 更新推荐用户ZSet（score=lastActiveAt时间戳）
            long score = LocalDateTime.now().toEpochSecond(ZoneOffset.UTC);
            socialCacheService.addRecommendedUser(userId, score);

            log.info("更新用户位置_成功");
            return true;
        } catch (Exception e) {
            log.error("更新用户位置失败", e);
            return false;
        }
    }

    private double calculateDistance(double lat1, double lng1, double lat2, double lng2) {
        double earthRadius = 6371;
        double dLat = Math.toRadians(lat2 - lat1);
        double dLng = Math.toRadians(lng2 - lng1);
        double a = Math.sin(dLat / 2) * Math.sin(dLat / 2)
                + Math.cos(Math.toRadians(lat1)) * Math.cos(Math.toRadians(lat2))
                * Math.sin(dLng / 2) * Math.sin(dLng / 2);
        double c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
        return earthRadius * c;
    }
}
