package com.xzll.social.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.math.BigDecimal;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 用户扩展资料表
 */
@Data
@TableName("user_profile_ext")
public class UserProfileExt implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 用户ID
     */
    @TableId(value = "user_id", type = IdType.AUTO)
    private Long userId;

    /**
     * 兴趣爱好（JSON格式）
     */
    private String interests;

    /**
     * 自我介绍
     */
    @TableField("self_introduction")
    private String selfIntroduction;

    /**
     * 城市
     */
    private String city;

    /**
     * 区县
     */
    private String district;

    /**
     * 经度
     */
    private BigDecimal longitude;

    /**
     * 纬度
     */
    private BigDecimal latitude;

    /**
     * 字体大小：1-小，2-中，3-大
     */
    @TableField("font_size")
    private Integer fontSize;

    /**
     * 语音自动播放：0-关闭，1-开启
     */
    @TableField("voice_auto_play")
    private Integer voiceAutoPlay;

    /**
     * 子用户ID
     */
    @TableField("child_user_id")
    private Long childUserId;

    /**
     * 最后活跃时间
     */
    @TableField("last_active_at")
    private LocalDateTime lastActiveAt;

    /**
     * 更新时间
     */
    @TableField("updated_at")
    private LocalDateTime updatedAt;

    /**
     * 昵称（非数据库字段，附近的人列表返回：user_full_name 为空则 user_name）
     */
    @TableField(exist = false)
    private String nickname;

    /**
     * 头像 URL（非数据库字段，附近的人列表返回：im_user.head_image）
     */
    @TableField(exist = false)
    private String avatar;

    /**
     * 距离（公里，非数据库字段，查询附近的人时计算）
     */
    @TableField(exist = false)
    private Double distance;
}
