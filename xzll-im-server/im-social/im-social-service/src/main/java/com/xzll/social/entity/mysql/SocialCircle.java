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
 * @Description: 社交圈子表
 */
@Data
@TableName("social_circle")
public class SocialCircle implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    /**
     * 圈子名称
     */
    private String name;

    /**
     * 圈子图标
     */
    private String icon;

    /**
     * 圈子描述
     */
    private String description;

    /**
     * 圈子分类
     */
    private String category;

    /**
     * 圈主ID
     */
    private Long ownerId;

    /**
     * 成员数
     */
    private Integer memberCount;

    /**
     * 帖子数
     */
    private Integer postCount;

    /**
     * 状态：1-正常，2-禁用
     */
    private Integer status;

    /**
     * 创建时间
     */
    private LocalDateTime createdAt;
}
