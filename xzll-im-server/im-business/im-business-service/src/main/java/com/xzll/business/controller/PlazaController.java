package com.xzll.business.controller;

import com.xzll.business.dto.response.GroupJoinRequestDTO;
import com.xzll.business.dto.response.PlazaGroupDTO;
import com.xzll.business.service.PlazaService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.CrossOrigin;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 群广场接口（ch7 D4）
 */
@Slf4j
@RestController
@RequestMapping("/api/plaza")
@CrossOrigin
public class PlazaController extends BaseController {

    @Resource
    private PlazaService plazaService;

    /**
     * 推荐群列表（按分类：同城/兴趣，复用 im_group 表数据）
     */
    @GetMapping("/groups")
    public WebBaseResponse<List<PlazaGroupDTO>> listGroups() {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        try {
            List<PlazaGroupDTO> groups = plazaService.listRecommendedGroups(userId);
            log.info("[群广场] 推荐群列表查询成功 - userId:{}, count:{}", userId, groups.size());
            return WebBaseResponse.returnResultSuccess(groups);
        } catch (Exception e) {
            log.error("[群广场] 推荐群列表查询失败 - userId:{}", userId, e);
            return WebBaseResponse.returnResultError("推荐群列表查询失败，请稍后重试");
        }
    }

    /**
     * 发起入群申请（审核制：申请→群主审批；body: {"groupId": "...", "message": "可选留言"}）
     */
    @PostMapping("/join")
    public WebBaseResponse<String> joinGroup(@RequestBody Map<String, String> request) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        String groupId = request.get("groupId");
        if (groupId == null || groupId.trim().isEmpty()) {
            return WebBaseResponse.returnResultError("groupId 不能为空");
        }
        String message = request.get("message");
        try {
            String requestId = plazaService.createJoinRequest(groupId.trim(), userId, message);
            return WebBaseResponse.returnResultSuccess("申请已发送，等待群主确认");
        } catch (Exception e) {
            log.warn("[群广场] 入群申请失败 - groupId:{}, userId:{}, reason:{}", groupId, userId, e.getMessage());
            return WebBaseResponse.returnResultError(e.getMessage() != null ? e.getMessage() : "申请失败，请稍后重试");
        }
    }

    /**
     * 群主查自己群的待审列表
     */
    @GetMapping("/join/requests")
    public WebBaseResponse<List<GroupJoinRequestDTO>> listJoinRequests(@RequestParam String groupId) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        if (groupId == null || groupId.trim().isEmpty()) {
            return WebBaseResponse.returnResultError("groupId 不能为空");
        }
        try {
            return WebBaseResponse.returnResultSuccess(plazaService.listPendingRequests(userId, groupId.trim()));
        } catch (Exception e) {
            log.warn("[群广场] 查询待审列表失败 - groupId:{}, owner:{}, reason:{}", groupId, userId, e.getMessage());
            return WebBaseResponse.returnResultError(e.getMessage() != null ? e.getMessage() : "查询失败，请稍后重试");
        }
    }

    /**
     * 群主审批（body: {"requestId": "...", "approve": true/false}）
     */
    @PostMapping("/join/handle")
    public WebBaseResponse<Boolean> handleJoinRequest(@RequestBody Map<String, Object> request) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        Object requestIdObj = request.get("requestId");
        Object approveObj = request.get("approve");
        if (requestIdObj == null || String.valueOf(requestIdObj).trim().isEmpty()) {
            return WebBaseResponse.returnResultError("requestId 不能为空");
        }
        if (approveObj == null) {
            return WebBaseResponse.returnResultError("approve 不能为空");
        }
        boolean approve = Boolean.parseBoolean(String.valueOf(approveObj));
        try {
            return WebBaseResponse.returnResultSuccess(
                    plazaService.handleJoinRequest(userId, String.valueOf(requestIdObj).trim(), approve));
        } catch (Exception e) {
            log.warn("[群广场] 审批失败 - requestId:{}, owner:{}, reason:{}", requestIdObj, userId, e.getMessage());
            return WebBaseResponse.returnResultError(e.getMessage() != null ? e.getMessage() : "操作失败，请稍后重试");
        }
    }

    /**
     * 我发出的入群申请及状态（客户端按钮态：申请中/已加入/被拒绝）
     */
    @GetMapping("/join/mine")
    public WebBaseResponse<List<GroupJoinRequestDTO>> myJoinRequests() {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        try {
            return WebBaseResponse.returnResultSuccess(plazaService.myJoinRequests(userId));
        } catch (Exception e) {
            log.error("[群广场] 查询我的申请失败 - userId:{}", userId, e);
            return WebBaseResponse.returnResultError("查询失败，请稍后重试");
        }
    }

    /**
     * 群主待审数（badge 用）
     */
    @GetMapping("/join/pending-count")
    public WebBaseResponse<Long> pendingJoinCount() {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        try {
            return WebBaseResponse.returnResultSuccess(plazaService.pendingJoinCount(userId));
        } catch (Exception e) {
            log.error("[群广场] 查询待审数失败 - userId:{}", userId, e);
            return WebBaseResponse.returnResultError("查询失败，请稍后重试");
        }
    }
}
