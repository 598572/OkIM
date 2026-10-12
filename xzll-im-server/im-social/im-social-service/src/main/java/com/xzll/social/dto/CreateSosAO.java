package com.xzll.social.dto;

import lombok.Data;

import java.math.BigDecimal;

/**
 * @Author: hzz
 * @Date: 2026-04-01
 * @Description: 创建SOS紧急呼叫请求参数
 */
@Data
public class CreateSosAO {

    private BigDecimal latitude;

    private BigDecimal longitude;

    private Long contactUserId;
}
