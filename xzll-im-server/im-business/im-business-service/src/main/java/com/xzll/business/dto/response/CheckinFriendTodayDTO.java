package com.xzll.business.dto.response;

import lombok.Data;

import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-08-25
 * @Description: 好友今日打卡明细（走查 7 轮：看到哪位朋友打卡了）
 */
@Data
public class CheckinFriendTodayDTO {

    /**
     * 好友用户ID
     */
    private String friendId;

    /**
     * 好友用户名
     */
    private String friendName;

    /**
     * 好友全称
     */
    private String friendFullName;

    /**
     * 好友头像完整URL（短链转换后；无头像为 null）
     */
    private String friendAvatar;

    /**
     * 习惯标识
     */
    private String habitKey;

    /**
     * 习惯名称
     */
    private String habitName;

    /**
     * 打卡时间
     */
    private LocalDateTime checkinTime;
}
