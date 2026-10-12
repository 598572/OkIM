package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotBlank;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 创建圈子请求参数
 */
@Data
public class CreateCircleAO {

    /**
     * 圈子名称
     */
    @NotBlank(message = "圈子名称不能为空")
    private String name;

    /**
     * 圈子图标URL
     */
    private String icon;

    /**
     * 圈子描述
     */
    private String description;

    /**
     * 圈子分类
     */
    @NotBlank(message = "圈子分类不能为空")
    private String category;
}
