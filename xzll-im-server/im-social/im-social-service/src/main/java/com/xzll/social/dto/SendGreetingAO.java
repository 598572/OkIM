package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 发送打招呼请求参数
 */
@Data
public class SendGreetingAO {

    /**
     * 接收用户ID
     */
    @NotNull(message = "接收用户ID不能为空")
    private Long toUserId;

    /**
     * 打招呼内容
     */
    @NotBlank(message = "打招呼内容不能为空")
    private String content;
}
