package com.xzll.auth.domain;

import lombok.Data;

/**
 * @Author: hzz
 * @Date: 2026/8/24
 * @Description: 设备列表项（ch7 设备管理）
 */
@Data
public class DeviceInfo {

    /**
     * 设备类型code（ImTerminalType.getCode()，1-Android 2-iOS 3-小程序 4-Web）
     */
    private int deviceTypeCode;

    /**
     * 设备类型文案（Android / iOS / 小程序 / Web）
     */
    private String deviceType;

    /**
     * 操作系统标签（与设备类型一致，当前无更细粒度OS信息）
     */
    private String osLabel;

    /**
     * 是否在线（Redis token key 存在即在线）
     */
    private boolean online;

    /**
     * 最后活跃时间（格式 yyyy-MM-dd HH:mm:ss，由 token key 创建时间推算）
     */
    private String lastActiveTime;
}
