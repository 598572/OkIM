package com.xzll.social.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 社交打招呼记录表
 */
@Data
@TableName("social_greeting")
public class SocialGreeting implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    /**
     * 发送者用户ID
     */
    private Long fromUserId;

    /**
     * 接收者用户ID
     */
    private Long toUserId;

    /**
     * 招呼内容
     */
    private String content;

    /**
     * 状态：0-待处理，1-已接受，2-已忽略
     */
    private Integer status;

    /**
     * 创建时间
     */
    private LocalDateTime createdAt;

    /**
     * 对方昵称（非表字段，PP-071：招呼列表要显示「谁打的招呼」）。
     * 收到的招呼填发送者（fromUserId）；发出的招呼填接收者（toUserId）。
     */
    @TableField(exist = false)
    private String nickname;

    /**
     * 对方头像（非表字段，PP-071）。语义同 {@link #nickname}。
     */
    @TableField(exist = false)
    private String avatar;
}
