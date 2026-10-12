package com.xzll.auth.domain;

import lombok.Data;
import com.xzll.common.constant.enums.ImTerminalType;

/**
 * @Author: hzz
 * @Date: 2025/8/13 20:10:00
 * @Description: Token验证请求对象
 */
@Data
public class TokenRequest {
    
    /**
     * JWT token
     */
    private String token;
    
    /**
     * 设备类型（必传）
     */
    private ImTerminalType deviceType;
} 