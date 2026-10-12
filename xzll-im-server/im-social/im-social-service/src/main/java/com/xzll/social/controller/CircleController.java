package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.CreateCircleAO;
import com.xzll.social.entity.mysql.SocialCircle;
import com.xzll.social.service.CircleService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 圈子管理控制器
 */
@Slf4j
@RestController
@RequestMapping("/social/circle")
@CrossOrigin
public class CircleController extends BaseController {

    @Resource
    private CircleService circleService;

    /**
     * 创建圈子
     *
     * @param createCircleAO 创建圈子请求参数
     * @return 圈子ID
     */
    @PostMapping("/create")
    public WebBaseResponse<Long> createCircle(@RequestBody CreateCircleAO createCircleAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[创建圈子] userId={}, name={}", currentUserId, createCircleAO.getName());

        try {
            SocialCircle circle = new SocialCircle();
            circle.setName(createCircleAO.getName());
            circle.setIcon(createCircleAO.getIcon());
            circle.setDescription(createCircleAO.getDescription());
            circle.setCategory(createCircleAO.getCategory());
            boolean result = circleService.createCircle(circle, currentUserId);
            return result ? WebBaseResponse.returnResultSuccess(circle.getId()) : WebBaseResponse.returnResultError("创建圈子失败");
        } catch (Exception e) {
            log.error("[创建圈子] 创建圈子失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("创建圈子失败：" + e.getMessage());
        }
    }

    /**
     * 获取圈子列表（按分类筛选）
     *
     * @param category 圈子分类（可选）
     * @param page     页码
     * @param size     每页数量
     * @return 圈子列表
     */
    @GetMapping("/list")
    public WebBaseResponse<Object> getCircleList(
            @RequestParam(required = false) String category,
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取圈子列表] userId={}, category={}, page={}, size={}", currentUserId, category, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(circleService.getCircleList(page, size));
        } catch (Exception e) {
            log.error("[获取圈子列表] 获取圈子列表失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取圈子列表失败：" + e.getMessage());
        }
    }

    /**
     * 获取圈子详情
     *
     * @param id 圈子ID
     * @return 圈子详情
     */
    @GetMapping("/detail/{id}")
    public WebBaseResponse<Object> getCircleDetail(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取圈子详情] userId={}, circleId={}", currentUserId, id);

        try {
            SocialCircle circle = circleService.getCircleById(String.valueOf(id));
            if (circle == null) {
                return WebBaseResponse.returnResultError("圈子不存在");
            }
            // SEC-11 F3: 归属校验（CWE-639）——限定圈主本人（若作者判定 detail 为公开浏览设计可回退本守卫，见 OpenSpec 标注）
            if (!String.valueOf(circle.getOwnerId()).equals(currentUserId)) {
                log.warn("[SEC-11] 非圈主读取圈子详情被拒，userId={}, circleId={}, owner={}",
                        currentUserId, id, circle.getOwnerId());
                return WebBaseResponse.returnResultError("无权限访问该圈子");
            }
            return WebBaseResponse.returnResultSuccess(circle);
        } catch (Exception e) {
            log.error("[获取圈子详情] 获取圈子详情失败, userId={}, circleId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("获取圈子详情失败：" + e.getMessage());
        }
    }

    /**
     * 加入圈子
     *
     * @param id 圈子ID
     * @return 操作结果
     */
    @PostMapping("/join/{id}")
    public WebBaseResponse<Boolean> joinCircle(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[加入圈子] userId={}, circleId={}", currentUserId, id);

        try {
            return WebBaseResponse.returnResultSuccess(circleService.joinCircle(String.valueOf(id), currentUserId));
        } catch (Exception e) {
            log.error("[加入圈子] 加入圈子失败, userId={}, circleId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("加入圈子失败：" + e.getMessage());
        }
    }

    /**
     * 退出圈子
     *
     * @param id 圈子ID
     * @return 操作结果
     */
    @PostMapping("/leave/{id}")
    public WebBaseResponse<Boolean> leaveCircle(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[退出圈子] userId={}, circleId={}", currentUserId, id);

        try {
            return WebBaseResponse.returnResultSuccess(circleService.quitCircle(String.valueOf(id), currentUserId));
        } catch (Exception e) {
            log.error("[退出圈子] 退出圈子失败, userId={}, circleId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("退出圈子失败：" + e.getMessage());
        }
    }

    /**
     * 获取圈子成员列表
     *
     * @param id   圈子ID
     * @param page 页码
     * @param size 每页数量
     * @return 成员列表
     */
    @GetMapping("/members/{id}")
    public WebBaseResponse<Object> getCircleMembers(
            @PathVariable Long id,
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取圈子成员] userId={}, circleId={}, page={}, size={}", currentUserId, id, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(circleService.getCircleMembers(String.valueOf(id), page, size));
        } catch (Exception e) {
            log.error("[获取圈子成员] 获取圈子成员失败, userId={}, circleId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("获取圈子成员失败：" + e.getMessage());
        }
    }

    /**
     * 获取圈子内的动态列表
     *
     * @param id   圈子ID
     * @param page 页码
     * @param size 每页数量
     * @return 动态列表
     */
    @GetMapping("/posts/{id}")
    public WebBaseResponse<Object> getCirclePosts(
            @PathVariable Long id,
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取圈子动态] userId={}, circleId={}, page={}, size={}", currentUserId, id, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(circleService.getCirclePosts(String.valueOf(id), page, size));
        } catch (Exception e) {
            log.error("[获取圈子动态] 获取圈子动态失败, userId={}, circleId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("获取圈子动态失败：" + e.getMessage());
        }
    }
}
