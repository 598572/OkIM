package com.xzll.console.vo;

import lombok.Data;

import java.time.LocalDateTime;

/**
 * 话题管理VO
 *
 * @author xzll
 */
@Data
public class SocialTopicVO {

    /**
     * 主键
     */
    private Long id;

    /**
     * 话题标题
     */
    private String title;

    /**
     * 话题描述
     */
    private String description;

    /**
     * 封面图URL
     */
    private String coverUrl;

    /**
     * 关联帖子数
     */
    private Integer postCount;

    /**
     * 状态：0-下架，1-上架
     */
    private Integer status;

    /**
     * 状态描述：0-下架，1-上架
     */
    private String statusDesc;

    /**
     * 话题开始时间
     */
    private LocalDateTime startDate;

    /**
     * 话题结束时间
     */
    private LocalDateTime endDate;

    /**
     * 创建时间
     */
    private LocalDateTime createdAt;
}
