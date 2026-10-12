package com.xzll.auth.domain;

import lombok.Data;

/**
 * @Author: hzz
 * @Date: 2026/8/24
 * @Description: 单设备下线请求对象（ch7 设备管理）
 */
@Data
public class DeviceOfflineRequest {

    /**
     * 设备类型code（必传，1-Android 2-iOS 3-小程序 4-Web）
     */
    private Integer deviceTypeCode;
}
