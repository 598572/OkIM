package com.xzll.business.controller;

import com.xzll.business.config.nacos.LiveKitConfig;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import io.jsonwebtoken.Jwts;
import io.jsonwebtoken.SignatureAlgorithm;
import lombok.Data;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import jakarta.annotation.Resource;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * LiveKit Token 控制器
 * 用于生成 LiveKit 音视频通话的 Token
 */
@Slf4j
@RestController
@RequestMapping("/api/livekit")
public class LiveKitController extends BaseController {

    @Resource
    private LiveKitConfig liveKitConfig;

    /**
     * 获取 LiveKit Token
     * SEC-11 F2（CWE-639）：入房身份一律取网关认证用户——userId 参数仅作断言（与当前用户
     * 不等即拒绝），防 A 铸造 B 身份的入房 JWT；roomName 限定格式白名单，防任意房间注入。
     *
     * @param roomName 房间名称
     * @param userId   用户 ID（断言值，必须与认证身份一致）
     * @return Token 信息
     */
    @PostMapping("/token")
    public WebBaseResponse<LiveKitTokenVO> getToken(
            @RequestParam String roomName,
            @RequestParam String userId
    ) {
        // SEC-11 F2: 身份收敛——参数仅作断言，铸造身份=认证身份
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            log.warn("[LiveKit][SEC-11] 未登录铸造被拒");
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        if (!currentUserId.equals(userId)) {
            log.warn("[LiveKit][SEC-11] 铸造身份与登录身份不一致被拒，当前用户: {}, 参数: {}", currentUserId, userId);
            return WebBaseResponse.returnResultError("无权限为其他用户生成Token");
        }
        // SEC-11 F2: 房间名格式白名单（字母/数字/-/_，1~128），防任意房间注入
        if (roomName == null || roomName.isEmpty() || roomName.length() > 128
                || !roomName.matches("[A-Za-z0-9_-]+")) {
            log.warn("[LiveKit][SEC-11] 房间名格式非法被拒，roomName 长度: {}", roomName == null ? 0 : roomName.length());
            return WebBaseResponse.returnResultError("房间名称格式不正确");
        }

        log.info("[LiveKit] 生成Token: roomName={}, userId={}", roomName, userId);
        try {
            String jwtToken = generateLiveKitToken(roomName, currentUserId);

            LiveKitTokenVO vo = new LiveKitTokenVO();
            vo.setWsUrl(liveKitConfig.getWsUrl());
            vo.setRoomName(roomName);
            vo.setToken(jwtToken);

            log.info("[LiveKit] Token生成成功");
            return WebBaseResponse.returnResultSuccess(vo);
        } catch (Exception e) {
            log.error("[LiveKit] Token生成失败", e);
            return WebBaseResponse.returnResultError("生成LiveKit Token失败，请稍后重试");
        }
    }

    /**
     * 生成 LiveKit Token (JWT)
     */
    private String generateLiveKitToken(String roomName, String userId) {
        long now = System.currentTimeMillis() / 1000;
        long exp = now + 3600; // 1小时过期

        // Video Grant
        Map<String, Object> videoGrant = new HashMap<>();
        videoGrant.put("roomJoin", true);
        videoGrant.put("room", roomName);
        videoGrant.put("canPublish", true);
        videoGrant.put("canSubscribe", true);
        videoGrant.put("canPublishData", true);

        return Jwts.builder()
                .setIssuer(liveKitConfig.getApiKey())
                .setSubject(userId)
                .setIssuedAt(new Date())
                .setExpiration(new Date(exp * 1000))
                .claim("video", videoGrant)
                .signWith(SignatureAlgorithm.HS256, liveKitConfig.getApiSecret().getBytes(StandardCharsets.UTF_8))
                .compact();
    }

    @Data
    public static class LiveKitTokenVO {
        /** WebSocket 地址 */
        private String wsUrl;
        /** 房间名称 */
        private String roomName;
        /** JWT Token */
        private String token;
    }
}
