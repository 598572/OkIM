package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import java.math.BigDecimal;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 创建活动请求参数
 */
@Data
public class CreateActivityAO {

    /**
     * 活动标题
     */
    @NotBlank(message = "活动标题不能为空")
    private String title;

    /**
     * 活动描述
     */
    private String description;

    /**
     * 活动类型
     */
    @NotBlank(message = "活动类型不能为空")
    private String activityType;

    /**
     * 活动地点
     */
    private String location;

    /**
     * 经度
     */
    private BigDecimal longitude;

    /**
     * 纬度
     */
    private BigDecimal latitude;

    /**
     * 活动时间（ISO格式）
     */
    @NotBlank(message = "活动时间不能为空")
    private String activityTime;

    /**
     * 最大参与人数
     */
    private Integer maxMembers;
}
