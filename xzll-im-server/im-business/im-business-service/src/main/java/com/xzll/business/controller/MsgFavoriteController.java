package com.xzll.business.controller;

import com.xzll.business.entity.mysql.ImMsgFavorite;
import com.xzll.business.service.MsgFavoriteService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.web.bind.annotation.*;

import java.util.Map;

/**
 * @Author: xiaomei (AI)
 * @Date: 2026/04/15
 * @Description: 消息收藏控制器 — 收藏/取消收藏/收藏列表
 */
@RestController
@RequestMapping("/api/msg/favorite")
@CrossOrigin
@Slf4j
public class MsgFavoriteController extends BaseController {

    @Autowired
    private MsgFavoriteService msgFavoriteService;

    /**
     * 添加收藏
     * POST /im-business/api/msg/favorite/add
     *
     * @param body 请求体: { msgId, fromUserId, toUserId, chatId, msgType, msgContent, groupId? }
     */
    @PostMapping("/add")
    public WebBaseResponse<Boolean> addFavorite(@RequestBody Map<String, Object> body) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        String msgId = (String) body.get("msgId");
        if (msgId == null || msgId.trim().isEmpty()) {
            return WebBaseResponse.returnResultError("msgId不能为空");
        }

        String fromUserId = (String) body.get("fromUserId");
        String toUserId = (String) body.get("toUserId");
        String chatId = (String) body.get("chatId");
        Integer msgType = body.get("msgType") != null ? ((Number) body.get("msgType")).intValue() : 1;
        String msgContent = (String) body.get("msgContent");
        String groupId = (String) body.get("groupId");

        try {
            boolean success = msgFavoriteService.addFavorite(userId, msgId, fromUserId, toUserId,
                    chatId, msgType, msgContent, groupId);
            if (success) {
                log.info("消息收藏成功: userId={}, msgId={}", userId, msgId);
                return WebBaseResponse.returnResultSuccess(true);
            } else {
                return WebBaseResponse.returnResultError("收藏失败");
            }
        } catch (Exception e) {
            log.error("消息收藏失败: userId={}, msgId={}", userId, msgId, e);
            return WebBaseResponse.returnResultError("收藏失败，请稍后重试");
        }
    }

    /**
     * 取消收藏
     * POST /im-business/api/msg/favorite/remove
     *
     * @param body 请求体: { msgId }
     */
    @PostMapping("/remove")
    public WebBaseResponse<Boolean> removeFavorite(@RequestBody Map<String, Object> body) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        String msgId = (String) body.get("msgId");
        if (msgId == null || msgId.trim().isEmpty()) {
            return WebBaseResponse.returnResultError("msgId不能为空");
        }

        try {
            boolean success = msgFavoriteService.removeFavorite(userId, msgId);
            if (success) {
                log.info("取消收藏成功: userId={}, msgId={}", userId, msgId);
                return WebBaseResponse.returnResultSuccess(true);
            } else {
                return WebBaseResponse.returnResultError("取消收藏失败，消息可能未被收藏");
            }
        } catch (Exception e) {
            log.error("取消收藏失败: userId={}, msgId={}", userId, msgId, e);
            return WebBaseResponse.returnResultError("取消收藏失败，请稍后重试");
        }
    }

    /**
     * 查询收藏列表（分页）
     * GET /im-business/api/msg/favorite/list?lastId=&pageSize=50
     *
     * @param lastId   上一页最后一条记录ID（首次不传）
     * @param pageSize 每页条数（默认50，最大100）
     */
    @GetMapping("/list")
    public WebBaseResponse<Map<String, Object>> getFavoriteList(
            @RequestParam(required = false) Long lastId,
            @RequestParam(required = false) Integer pageSize) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        try {
            Map<String, Object> result = msgFavoriteService.getFavoriteList(userId, lastId, pageSize);
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("查询收藏列表失败: userId={}", userId, e);
            return WebBaseResponse.returnResultError("查询收藏列表失败，请稍后重试");
        }
    }

    /**
     * 检查消息是否已收藏
     * GET /im-business/api/msg/favorite/check?msgId=xxx
     */
    @GetMapping("/check")
    public WebBaseResponse<Boolean> checkFavorite(@RequestParam String msgId) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        try {
            boolean isFav = msgFavoriteService.isFavorite(userId, msgId);
            return WebBaseResponse.returnResultSuccess(isFav);
        } catch (Exception e) {
            log.error("检查收藏状态失败: userId={}, msgId={}", userId, msgId, e);
            return WebBaseResponse.returnResultError("查询失败，请稍后重试");
        }
    }
}
