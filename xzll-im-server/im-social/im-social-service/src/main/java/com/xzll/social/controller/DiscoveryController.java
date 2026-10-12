package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.exception.XzllBusinessException;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.UpdateLocationAO;
import com.xzll.social.service.DiscoveryService;
import com.xzll.social.service.PostService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 发现页控制器（附近的人、推荐用户、热门动态）
 */
@Slf4j
@RestController
@RequestMapping("/social/discovery")
@CrossOrigin
public class DiscoveryController extends BaseController {

    @Resource
    private DiscoveryService discoveryService;

    @Resource
    private PostService postService;

    /**
     * 获取附近的人
     *
     * @param longitude 经度
     * @param latitude  纬度
     * @param distance  距离范围（公里）
     * @param page      页码
     * @param size      每页数量
     * @return 附近用户列表
     */
    @GetMapping("/nearby")
    public WebBaseResponse<Object> getNearbyUsers(
            @RequestParam(required = false) BigDecimal longitude,
            @RequestParam(required = false) BigDecimal latitude,
            @RequestParam(defaultValue = "10") Double distance,
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        if (longitude == null || latitude == null) {
            return WebBaseResponse.returnResultSuccess(java.util.Collections.emptyList());
        }

        log.info("[获取附近的人] userId={}, lng={}, lat={}, distance={}", currentUserId, longitude, latitude, distance);

        try {
            return WebBaseResponse.returnResultSuccess(discoveryService.getNearbyUsers(currentUserId, longitude.doubleValue(), latitude.doubleValue(), distance, page, size));
        } catch (Exception e) {
            log.error("[获取附近的人] 获取附近的人失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取附近的人失败：" + e.getMessage());
        }
    }

    /**
     * 上报当前位置（供「附近的人」发现链路写入 user_profile_ext + Redis GEO）
     *
     * @param updateLocationAO 经纬度
     * @return 操作结果
     */
    @PostMapping("/location")
    public WebBaseResponse<Boolean> updateUserLocation(@RequestBody UpdateLocationAO updateLocationAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[上报位置] userId={}, lng={}, lat={}", currentUserId, updateLocationAO.getLng(), updateLocationAO.getLat());

        try {
            boolean result = discoveryService.updateUserLocation(
                    currentUserId,
                    updateLocationAO.getLng().doubleValue(),
                    updateLocationAO.getLat().doubleValue());
            return result ? WebBaseResponse.returnResultSuccess(true) : WebBaseResponse.returnResultError("位置上报失败");
        } catch (Exception e) {
            log.error("[上报位置] 位置上报失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("位置上报失败：" + e.getMessage());
        }
    }

    /**
     * 获取推荐用户
     *
     * @param page 页码
     * @param size 每页数量
     * @return 推荐用户列表
     */
    @GetMapping("/recommend")
    public WebBaseResponse<Object> getRecommendUsers(
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取推荐用户] userId={}, page={}, size={}", currentUserId, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(discoveryService.getRecommendedUsers(currentUserId, page, size));
        } catch (Exception e) {
            log.error("[获取推荐用户] 获取推荐用户失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取推荐用户失败：" + e.getMessage());
        }
    }

    /**
     * 获取热门动态
     *
     * @param page 页码
     * @param size 每页数量
     * @return 热门动态列表
     */
    @GetMapping("/hot-posts")
    public WebBaseResponse<Object> getHotPosts(
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取热门动态] userId={}, page={}, size={}", currentUserId, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(postService.getHotPosts(currentUserId, page, size));
        } catch (XzllBusinessException e) {
            log.warn("[朋友圈权限] 获取热门动态无权限, userId={}", currentUserId);
            return WebBaseResponse.returnResultError(e.getCode(), e.getMsg());
        } catch (Exception e) {
            log.error("[获取热门动态] 获取热门动态失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取热门动态失败：" + e.getMessage());
        }
    }
}
