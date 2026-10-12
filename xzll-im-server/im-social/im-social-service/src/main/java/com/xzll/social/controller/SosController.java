package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.CreateSosAO;
import com.xzll.social.entity.mysql.SosRecord;
import com.xzll.social.service.SosService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026-04-01
 * @Description: SOS紧急呼叫控制器
 */
@Slf4j
@RestController
@RequestMapping("/health/sos")
@CrossOrigin
public class SosController extends BaseController {

    @Resource
    private SosService sosService;

    @PostMapping("/trigger")
    public WebBaseResponse<Long> triggerSos(@RequestBody CreateSosAO createSosAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[触发SOS] userId={}, contactUserId={}", currentUserId, createSosAO.getContactUserId());

        try {
            SosRecord sosRecord = new SosRecord();
            sosRecord.setUserId(Long.parseLong(currentUserId));
            sosRecord.setLatitude(createSosAO.getLatitude());
            sosRecord.setLongitude(createSosAO.getLongitude());
            sosRecord.setContactUserId(createSosAO.getContactUserId());

            Long sosId = sosService.createSos(sosRecord);
            if (sosId != null) {
                return WebBaseResponse.returnResultSuccess(sosId);
            }
            return WebBaseResponse.returnResultError("触发SOS失败");
        } catch (Exception e) {
            log.error("[触发SOS] 失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("触发SOS失败：" + e.getMessage());
        }
    }

    @PutMapping("/status")
    public WebBaseResponse<Boolean> updateSosStatus(@RequestBody Map<String, Object> params) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        Object idObj = params.get("id");
        String status = (String) params.get("status");

        if (idObj == null || status == null) {
            return WebBaseResponse.returnResultError("参数不完整");
        }

        Long id = Long.parseLong(idObj.toString());
        log.info("[更新SOS状态] userId={}, id={}, status={}", currentUserId, id, status);

        try {
            boolean result = sosService.updateSosStatus(id, status);
            return result ? WebBaseResponse.returnResultSuccess(true) : WebBaseResponse.returnResultError("更新SOS状态失败");
        } catch (Exception e) {
            log.error("[更新SOS状态] 失败, userId={}, id={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("更新SOS状态失败：" + e.getMessage());
        }
    }

    @GetMapping("/history")
    public WebBaseResponse<List<SosRecord>> getSosHistory() {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[查询SOS历史] userId={}", currentUserId);

        try {
            List<SosRecord> list = sosService.getSosHistory(Long.parseLong(currentUserId));
            return WebBaseResponse.returnResultSuccess(list);
        } catch (Exception e) {
            log.error("[查询SOS历史] 失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("查询SOS历史失败：" + e.getMessage());
        }
    }
}
