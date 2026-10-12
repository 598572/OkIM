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
 * @Description: 社交圈子成员表
 */
@Data
@TableName("social_circle_member")
public class SocialCircleMember implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    /**
     * 圈子ID
     */
    private Long circleId;

    /**
     * 用户ID
     */
    private Long userId;

    /**
     * 角色：0-普通成员，1-圈主，2-管理员
     */
    private Integer role;

    /**
     * 加入时间
     */
    private LocalDateTime joinedAt;
}
