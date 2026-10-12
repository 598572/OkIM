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
 * @Description: 社交点赞记录表
 */
@Data
@TableName("social_like")
public class SocialLike implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    /**
     * 用户ID
     */
    private Long userId;

    /**
     * 目标ID（帖子ID或评论ID）
     */
    private Long targetId;

    /**
     * 目标类型：1-帖子，2-评论
     */
    private Integer targetType;

    /**
     * 创建时间
     */
    private LocalDateTime createdAt;
}
