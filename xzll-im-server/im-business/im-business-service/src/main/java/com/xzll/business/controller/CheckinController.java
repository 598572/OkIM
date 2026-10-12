package com.xzll.business.controller;

import com.xzll.business.dto.response.CheckinFriendTodayDTO;
import com.xzll.business.dto.response.CheckinHabitStatusDTO;
import com.xzll.business.service.CheckinService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.CrossOrigin;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 一起打卡接口（ch7 D3）
 */
@Slf4j
@RestController
@RequestMapping("/api/checkin")
@CrossOrigin
public class CheckinController extends BaseController {

    @Resource
    private CheckinService checkinService;

    /**
     * 今日打卡状态查询：习惯列表 + 今日是否已打卡 + 连续天数
     */
    @GetMapping("/today")
    public WebBaseResponse<List<CheckinHabitStatusDTO>> getTodayStatus() {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        try {
            List<CheckinHabitStatusDTO> status = checkinService.getTodayStatus(userId);
            log.info("[打卡] 今日状态查询成功 - userId:{}, habitCount:{}", userId, status.size());
            return WebBaseResponse.returnResultSuccess(status);
        } catch (Exception e) {
            log.error("[打卡] 今日状态查询失败 - userId:{}", userId, e);
            return WebBaseResponse.returnResultError("打卡状态查询失败，请稍后重试");
        }
    }

    /**
     * 打卡（body: {"habitKey": "sleep"}）
     */
    @PostMapping("/do")
    public WebBaseResponse<String> doCheckin(@RequestBody Map<String, String> request) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        String habitKey = request.get("habitKey");
        if (habitKey == null || habitKey.trim().isEmpty()) {
            return WebBaseResponse.returnResultError("habitKey 不能为空");
        }
        try {
            checkinService.doCheckin(userId, habitKey.trim());
            return WebBaseResponse.returnResultSuccess("打卡成功");
        } catch (Exception e) {
            log.warn("[打卡] 打卡失败 - userId:{}, habitKey:{}, reason:{}", userId, habitKey, e.getMessage());
            return WebBaseResponse.returnResultError(e.getMessage() != null ? e.getMessage() : "打卡失败，请稍后重试");
        }
    }

    /**
     * 取消今日打卡（body: {"habitKey": "sleep"}）
     */
    @PostMapping("/cancel")
    public WebBaseResponse<String> cancelCheckin(@RequestBody Map<String, String> request) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        String habitKey = request.get("habitKey");
        if (habitKey == null || habitKey.trim().isEmpty()) {
            return WebBaseResponse.returnResultError("habitKey 不能为空");
        }
        try {
            checkinService.cancelCheckin(userId, habitKey.trim());
            return WebBaseResponse.returnResultSuccess("取消打卡成功");
        } catch (Exception e) {
            log.warn("[打卡] 取消打卡失败 - userId:{}, habitKey:{}, reason:{}", userId, habitKey, e.getMessage());
            return WebBaseResponse.returnResultError(e.getMessage() != null ? e.getMessage() : "取消打卡失败，请稍后重试");
        }
    }

    /**
     * 好友最近打卡动态（简化）：好友中今日已打卡的人数
     */
    @GetMapping("/friends/today")
    public WebBaseResponse<Integer> getFriendsTodayCheckinCount() {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        try {
            int count = checkinService.getFriendsTodayCheckinCount(userId);
            log.info("[打卡] 好友今日打卡数查询成功 - userId:{}, count:{}", userId, count);
            return WebBaseResponse.returnResultSuccess(count);
        } catch (Exception e) {
            log.error("[打卡] 好友今日打卡数查询失败 - userId:{}", userId, e);
            return WebBaseResponse.returnResultError("查询失败，请稍后重试");
        }
    }

    /**
     * 好友今日打卡明细（走查 7 轮）：昵称/头像/习惯/时间
     */
    @GetMapping("/friends/today/detail")
    public WebBaseResponse<List<CheckinFriendTodayDTO>> getFriendsTodayCheckinDetail() {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        try {
            List<CheckinFriendTodayDTO> detail = checkinService.getFriendsTodayCheckinDetail(userId);
            return WebBaseResponse.returnResultSuccess(detail);
        } catch (Exception e) {
            log.error("[打卡] 好友今日打卡明细查询失败 - userId:{}", userId, e);
            return WebBaseResponse.returnResultError("查询失败，请稍后重试");
        }
    }
}
