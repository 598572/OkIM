package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import java.time.LocalDate;

/**
 * @Author: hzz
 * @Date: 2026-04-01
 * @Description: 添加用药记录请求参数
 */
@Data
public class AddMedicationAO {

    /**
     * 用药记录ID（更新时必传）
     */
    private Long id;

    @NotBlank(message = "药品名称不能为空")
    private String medicineName;

    @NotBlank(message = "剂量不能为空")
    private String dosage;

    @NotBlank(message = "服药频率不能为空")
    private String frequency;

    private String timePoints;

    @NotNull(message = "开始日期不能为空")
    private LocalDate startDate;

    private LocalDate endDate;
}
