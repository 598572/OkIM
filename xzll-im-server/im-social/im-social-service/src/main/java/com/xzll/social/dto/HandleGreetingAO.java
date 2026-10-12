package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotNull;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 处理打招呼请求参数
 */
@Data
public class HandleGreetingAO {

    /**
     * 打招呼记录ID
     */
    @NotNull(message = "打招呼记录ID不能为空")
    private Long greetingId;

    /**
     * 处理动作：0-接受，1-忽略
     */
    @NotNull(message = "处理动作不能为空")
    private Integer action;
}
