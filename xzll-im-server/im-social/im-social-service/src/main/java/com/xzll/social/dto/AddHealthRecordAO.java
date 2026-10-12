package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import java.math.BigDecimal;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-04-01
 * @Description: 添加健康数据记录请求参数
 */
@Data
public class AddHealthRecordAO {

    @NotBlank(message = "记录类型不能为空")
    private String recordType;

    @NotNull(message = "记录值不能为空")
    private BigDecimal value;

    private String unit;

    @NotNull(message = "记录时间不能为空")
    private LocalDateTime recordTime;

    private String note;
}
