package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.CreateActivityAO;
import com.xzll.social.entity.mysql.SocialActivity;
import com.xzll.social.service.ActivityService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 活动管理控制器
 */
@Slf4j
@RestController
@RequestMapping("/social/activity")
@CrossOrigin
public class ActivityController extends BaseController {

    @Resource
    private ActivityService activityService;

    /**
     * 创建活动
     *
     * @param createActivityAO 创建活动请求参数
     * @return 活动ID
     */
    @PostMapping("/create")
    public WebBaseResponse<Long> createActivity(@RequestBody CreateActivityAO createActivityAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[创建活动] userId={}, title={}", currentUserId, createActivityAO.getTitle());

        try {
            SocialActivity activity = new SocialActivity();
            activity.setUserId(Long.valueOf(currentUserId));
            activity.setTitle(createActivityAO.getTitle());
            activity.setDescription(createActivityAO.getDescription());
            activity.setActivityType(createActivityAO.getActivityType());
            activity.setLocation(createActivityAO.getLocation());
            activity.setLongitude(createActivityAO.getLongitude());
            activity.setLatitude(createActivityAO.getLatitude());
            activity.setActivityTime(LocalDateTime.parse(createActivityAO.getActivityTime()));
            activity.setMaxMembers(createActivityAO.getMaxMembers());
            boolean result = activityService.createActivity(activity);
            return result ? WebBaseResponse.returnResultSuccess(activity.getId()) : WebBaseResponse.returnResultError("创建活动失败");
        } catch (Exception e) {
            log.error("[创建活动] 创建活动失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("创建活动失败：" + e.getMessage());
        }
    }

    /**
     * 获取活动列表（支持位置筛选）
     *
     * @param longitude 经度（可选，用于位置筛选）
     * @param latitude  纬度（可选，用于位置筛选）
     * @param distance  距离范围（公里，可选）
     * @param page      页码
     * @param size      每页数量
     * @return 活动列表
     */
    @GetMapping("/list")
    public WebBaseResponse<Object> getActivityList(
            @RequestParam(required = false) BigDecimal longitude,
            @RequestParam(required = false) BigDecimal latitude,
            @RequestParam(required = false) Double distance,
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取活动列表] userId={}, page={}, size={}", currentUserId, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(activityService.getActivityList(page, size));
        } catch (Exception e) {
            log.error("[获取活动列表] 获取活动列表失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取活动列表失败：" + e.getMessage());
        }
    }

    /**
     * 获取活动详情
     *
     * @param id 活动ID
     * @return 活动详情
     */
    @GetMapping("/detail/{id}")
    public WebBaseResponse<Object> getActivityDetail(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取活动详情] userId={}, activityId={}", currentUserId, id);

        try {
            SocialActivity activity = activityService.getActivityById(String.valueOf(id));
            if (activity == null) {
                return WebBaseResponse.returnResultError("活动不存在");
            }
            // SEC-11 F3: 归属校验（CWE-639）——限定活动创建者本人（若作者判定 detail 为公开浏览设计可回退本守卫，见 OpenSpec 标注）
            if (!String.valueOf(activity.getUserId()).equals(currentUserId)) {
                log.warn("[SEC-11] 非创建者读取活动详情被拒，userId={}, activityId={}, owner={}",
                        currentUserId, id, activity.getUserId());
                return WebBaseResponse.returnResultError("无权限访问该活动");
            }
            return WebBaseResponse.returnResultSuccess(activity);
        } catch (Exception e) {
            log.error("[获取活动详情] 获取活动详情失败, userId={}, activityId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("获取活动详情失败：" + e.getMessage());
        }
    }

    /**
     * 报名参加活动
     *
     * @param id 活动ID
     * @return 操作结果
     */
    @PostMapping("/join/{id}")
    public WebBaseResponse<Boolean> joinActivity(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[报名活动] userId={}, activityId={}", currentUserId, id);

        try {
            return WebBaseResponse.returnResultSuccess(activityService.joinActivity(String.valueOf(id), currentUserId));
        } catch (Exception e) {
            log.error("[报名活动] 报名活动失败, userId={}, activityId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("报名活动失败：" + e.getMessage());
        }
    }

    /**
     * 取消报名活动
     *
     * @param id 活动ID
     * @return 操作结果
     */
    @PostMapping("/cancel/{id}")
    public WebBaseResponse<Boolean> cancelJoin(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[取消报名] userId={}, activityId={}", currentUserId, id);

        try {
            return WebBaseResponse.returnResultSuccess(activityService.cancelJoin(String.valueOf(id), currentUserId));
        } catch (Exception e) {
            log.error("[取消报名] 取消报名失败, userId={}, activityId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("取消报名失败：" + e.getMessage());
        }
    }

    /**
     * 获取附近活动列表
     *
     * @param longitude 经度
     * @param latitude  纬度
     * @param distance  距离范围（公里）
     * @param page      页码
     * @param size      每页数量
     * @return 附近活动列表
     */
    @GetMapping("/nearby")
    public WebBaseResponse<Object> getNearbyActivities(
            @RequestParam BigDecimal longitude,
            @RequestParam BigDecimal latitude,
            @RequestParam(defaultValue = "10") Double distance,
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取附近活动] userId={}, lng={}, lat={}, distance={}", currentUserId, longitude, latitude, distance);

        try {
            return WebBaseResponse.returnResultSuccess(activityService.getNearbyActivities(longitude.doubleValue(), latitude.doubleValue(), distance, page, size));
        } catch (Exception e) {
            log.error("[获取附近活动] 获取附近活动失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取附近活动失败：" + e.getMessage());
        }
    }
}
