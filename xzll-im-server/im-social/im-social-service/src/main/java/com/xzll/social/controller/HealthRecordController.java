package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.AddHealthRecordAO;
import com.xzll.social.entity.mysql.HealthRecord;
import com.xzll.social.service.HealthRecordService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026-04-01
 * @Description: 健康数据记录控制器
 */
@Slf4j
@RestController
@RequestMapping("/health/record")
@CrossOrigin
public class HealthRecordController extends BaseController {

    @Resource
    private HealthRecordService healthRecordService;

    @PostMapping("/add")
    public WebBaseResponse<Boolean> addRecord(@RequestBody AddHealthRecordAO addHealthRecordAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[添加健康记录] userId={}, recordType={}", currentUserId, addHealthRecordAO.getRecordType());

        try {
            HealthRecord record = new HealthRecord();
            record.setUserId(Long.parseLong(currentUserId));
            record.setRecordType(addHealthRecordAO.getRecordType());
            record.setValue(addHealthRecordAO.getValue());
            record.setUnit(addHealthRecordAO.getUnit());
            record.setRecordTime(addHealthRecordAO.getRecordTime());
            record.setNote(addHealthRecordAO.getNote());

            boolean result = healthRecordService.addRecord(record);
            return result ? WebBaseResponse.returnResultSuccess(true) : WebBaseResponse.returnResultError("添加健康记录失败");
        } catch (Exception e) {
            log.error("[添加健康记录] 失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("添加健康记录失败：" + e.getMessage());
        }
    }

    @GetMapping("/list")
    public WebBaseResponse<List<HealthRecord>> getRecordList(
            @RequestParam(required = false) String recordType) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[查询健康记录列表] userId={}, recordType={}", currentUserId, recordType);

        try {
            List<HealthRecord> list = healthRecordService.getRecordList(Long.parseLong(currentUserId), recordType);
            return WebBaseResponse.returnResultSuccess(list);
        } catch (Exception e) {
            log.error("[查询健康记录列表] 失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("查询健康记录列表失败：" + e.getMessage());
        }
    }

    @GetMapping("/latest")
    public WebBaseResponse<List<HealthRecord>> getLatestRecords() {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[查询最新健康记录] userId={}", currentUserId);

        try {
            List<HealthRecord> list = healthRecordService.getLatestRecords(Long.parseLong(currentUserId));
            return WebBaseResponse.returnResultSuccess(list);
        } catch (Exception e) {
            log.error("[查询最新健康记录] 失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("查询最新健康记录失败：" + e.getMessage());
        }
    }

    @DeleteMapping("/delete/{id}")
    public WebBaseResponse<Boolean> deleteRecord(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[删除健康记录] userId={}, id={}", currentUserId, id);

        try {
            boolean result = healthRecordService.deleteRecord(id, Long.parseLong(currentUserId));
            return result ? WebBaseResponse.returnResultSuccess(true) : WebBaseResponse.returnResultError("删除健康记录失败");
        } catch (Exception e) {
            log.error("[删除健康记录] 失败, userId={}, id={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("删除健康记录失败：" + e.getMessage());
        }
    }
}
