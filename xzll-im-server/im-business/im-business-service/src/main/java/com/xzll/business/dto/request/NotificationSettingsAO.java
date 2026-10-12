package com.xzll.business.dto.request;

import jakarta.validation.constraints.Pattern;
import lombok.Data;

import java.io.Serializable;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 通知设置 AO (Application Object)
 * 用于用户自定义推送通知偏好
 * P1-3: 添加 quietHoursStart/quietHoursEnd 格式校验
 */
@Data
public class NotificationSettingsAO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 总推送开关（true=开启推送, false=关闭所有推送）
     */
    private Boolean pushEnabled;

    /**
     * 群聊推送开关（true=群消息推送, false=关闭群消息推送）
     */
    private Boolean groupPushEnabled;

    /**
     * C2C私聊推送开关（true=私聊消息推送, false=关闭私聊消息推送）
     */
    private Boolean c2cPushEnabled;

    /**
     * 免打扰开始时间（格式: HH:mm，如 "22:00"）
     * null表示不设置免打扰
     * P1-3: 添加 @Pattern 校验 HH:mm 格式
     */
    @Pattern(regexp = "^([01]\\d|2[0-3]):[0-5]\\d$", message = "免打扰开始时间格式错误，请使用 HH:mm 格式（如 22:00）")
    private String quietHoursStart;

    /**
     * 免打扰结束时间（格式: HH:mm，如 "07:00"）
     * null表示不设置免打扰
     * P1-3: 添加 @Pattern 校验 HH:mm 格式
     */
    @Pattern(regexp = "^([01]\\d|2[0-3]):[0-5]\\d$", message = "免打扰结束时间格式错误，请使用 HH:mm 格式（如 07:00）")
    private String quietHoursEnd;

    /**
     * 是否显示消息预览（true=通知中显示消息内容, false=仅显示"您有一条新消息"）
     */
    private Boolean showPreview;

    /**
     * 默认构造 - 设置默认值
     */
    public NotificationSettingsAO() {
        this.pushEnabled = true;
        this.groupPushEnabled = true;
        this.c2cPushEnabled = true;
        this.quietHoursStart = null;
        this.quietHoursEnd = null;
        this.showPreview = true;
    }
}
