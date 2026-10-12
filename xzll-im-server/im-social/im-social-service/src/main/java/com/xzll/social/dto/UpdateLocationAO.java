package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotNull;

import java.math.BigDecimal;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 位置上报请求参数（附近的人发现链路）
 */
@Data
public class UpdateLocationAO {

    /**
     * 经度
     */
    @NotNull(message = "经度不能为空")
    private BigDecimal lng;

    /**
     * 纬度
     */
    @NotNull(message = "纬度不能为空")
    private BigDecimal lat;
}
