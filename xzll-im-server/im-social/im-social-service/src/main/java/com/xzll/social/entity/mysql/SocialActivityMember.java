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
 * @Description: 社交活动成员表
 */
@Data
@TableName("social_activity_member")
public class SocialActivityMember implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    /**
     * 活动ID
     */
    private Long activityId;

    /**
     * 用户ID
     */
    private Long userId;

    /**
     * 状态：0-已报名，1-已签到，2-已取消
     */
    private Integer status;

    /**
     * 加入时间
     */
    private LocalDateTime joinedAt;
}
