package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.AddMedicationAO;
import com.xzll.social.entity.mysql.HealthMedication;
import com.xzll.social.service.MedicationService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026-04-01
 * @Description: 用药管理控制器
 */
@Slf4j
@RestController
@RequestMapping("/health/medication")
@CrossOrigin
public class MedicationController extends BaseController {

    @Resource
    private MedicationService medicationService;

    @PostMapping("/add")
    public WebBaseResponse<Boolean> addMedication(@RequestBody AddMedicationAO addMedicationAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[添加用药记录] userId={}, medicineName={}", currentUserId, addMedicationAO.getMedicineName());

        try {
            HealthMedication medication = new HealthMedication();
            medication.setUserId(Long.parseLong(currentUserId));
            medication.setMedicineName(addMedicationAO.getMedicineName());
            medication.setDosage(addMedicationAO.getDosage());
            medication.setFrequency(addMedicationAO.getFrequency());
            medication.setTimePoints(addMedicationAO.getTimePoints());
            medication.setStartDate(addMedicationAO.getStartDate());
            medication.setEndDate(addMedicationAO.getEndDate());
            medication.setStatus(1);

            boolean result = medicationService.addMedication(medication);
            return result ? WebBaseResponse.returnResultSuccess(true) : WebBaseResponse.returnResultError("添加用药记录失败");
        } catch (Exception e) {
            log.error("[添加用药记录] 失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("添加用药记录失败：" + e.getMessage());
        }
    }

    @GetMapping("/list")
    public WebBaseResponse<List<HealthMedication>> getMedicationList() {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[查询用药列表] userId={}", currentUserId);

        try {
            List<HealthMedication> list = medicationService.getMedicationList(Long.parseLong(currentUserId));
            return WebBaseResponse.returnResultSuccess(list);
        } catch (Exception e) {
            log.error("[查询用药列表] 失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("查询用药列表失败：" + e.getMessage());
        }
    }

    @GetMapping("/detail/{id}")
    public WebBaseResponse<HealthMedication> getMedicationDetail(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[查询用药详情] userId={}, id={}", currentUserId, id);

        try {
            HealthMedication medication = medicationService.getMedicationById(id);
            if (medication == null) {
                return WebBaseResponse.returnResultError("用药记录不存在");
            }
            // SEC-11 F3: 归属校验（CWE-639）——仅记录属主可读
            if (!String.valueOf(medication.getUserId()).equals(currentUserId)) {
                log.warn("[SEC-11] 非属主读取用药记录被拒，userId={}, id={}, owner={}",
                        currentUserId, id, medication.getUserId());
                return WebBaseResponse.returnResultError("无权限访问该用药记录");
            }
            return WebBaseResponse.returnResultSuccess(medication);
        } catch (Exception e) {
            log.error("[查询用药详情] 失败, userId={}, id={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("查询用药详情失败：" + e.getMessage());
        }
    }

    @PutMapping("/update")
    public WebBaseResponse<Boolean> updateMedication(@RequestBody AddMedicationAO addMedicationAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[更新用药记录] userId={}", currentUserId);

        try {
            if (addMedicationAO.getId() == null) {
                return WebBaseResponse.returnResultError("用药记录ID不能为空");
            }
            // SEC-11 F3: 归属校验（CWE-639/639 记录劫持）——先确认记录属主本人，再回填原 userId 更新
            // （原实现 updateById 整对象覆盖会把记录 userId 改写为操作者，B 可劫持 A 的记录）
            HealthMedication existing = medicationService.getMedicationById(addMedicationAO.getId());
            if (existing == null) {
                return WebBaseResponse.returnResultError("用药记录不存在");
            }
            if (!String.valueOf(existing.getUserId()).equals(currentUserId)) {
                log.warn("[SEC-11] 非属主更新用药记录被拒，userId={}, id={}, owner={}",
                        currentUserId, addMedicationAO.getId(), existing.getUserId());
                return WebBaseResponse.returnResultError("无权限更新该用药记录");
            }
            HealthMedication medication = new HealthMedication();
            medication.setId(addMedicationAO.getId());
            medication.setUserId(existing.getUserId());
            medication.setMedicineName(addMedicationAO.getMedicineName());
            medication.setDosage(addMedicationAO.getDosage());
            medication.setFrequency(addMedicationAO.getFrequency());
            medication.setTimePoints(addMedicationAO.getTimePoints());
            medication.setStartDate(addMedicationAO.getStartDate());
            medication.setEndDate(addMedicationAO.getEndDate());
            medication.setStatus(1);
            boolean result = medicationService.updateMedication(medication);
            return result ? WebBaseResponse.returnResultSuccess(true) : WebBaseResponse.returnResultError("更新用药记录失败");
        } catch (Exception e) {
            log.error("[更新用药记录] 失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("更新用药记录失败：" + e.getMessage());
        }
    }

    @DeleteMapping("/delete/{id}")
    public WebBaseResponse<Boolean> deleteMedication(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[删除用药记录] userId={}, id={}", currentUserId, id);

        try {
            boolean result = medicationService.deleteMedication(id, Long.parseLong(currentUserId));
            return result ? WebBaseResponse.returnResultSuccess(true) : WebBaseResponse.returnResultError("删除用药记录失败");
        } catch (Exception e) {
            log.error("[删除用药记录] 失败, userId={}, id={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("删除用药记录失败：" + e.getMessage());
        }
    }
}
