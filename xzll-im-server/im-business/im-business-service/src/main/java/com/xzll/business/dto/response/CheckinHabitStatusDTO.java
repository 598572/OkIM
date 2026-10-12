package com.xzll.business.dto.response;

import lombok.Data;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 今日打卡状态响应 DTO（ch7 一起打卡）
 */
@Data
public class CheckinHabitStatusDTO {

    /**
     * 习惯标识：sleep / fitness / reading
     */
    private String habitKey;

    /**
     * 习惯名称：早睡 / 健身 / 阅读
     */
    private String habitName;

    /**
     * 今日是否已打卡
     */
    private Boolean todayChecked;

    /**
     * 已连续坚持天数（今天未打卡时统计截至昨天）
     */
    private Integer streakDays;
}
