package com.xzll.social.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 社交话题表
 */
@Data
@TableName("social_topic")
public class SocialTopic implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    @TableId(value = "id", type = IdType.AUTO)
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
     * 状态：1-正常，2-禁用
     */
    private Integer status;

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
