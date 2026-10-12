package com.xzll.console.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 社交话题表（im-social 共享表 social_topic，后台直查模式）
 *
 * @author xzll
 */
@Data
@TableName("social_topic")
public class SocialTopicDO implements Serializable {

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
     * 状态：0-下架，1-上架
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
