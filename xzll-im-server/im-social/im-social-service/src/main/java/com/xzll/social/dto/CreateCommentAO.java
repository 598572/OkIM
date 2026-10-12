package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 评论动态请求参数
 */
@Data
public class CreateCommentAO {

    /**
     * 动态ID
     */
    @NotNull(message = "动态ID不能为空")
    private Long postId;

    /**
     * 父评论ID（不传则为一级评论）
     */
    private Long parentId;

    /**
     * 回复的目标用户ID（可选，与 parentId 搭配实现「A 回复 B」楼层）
     */
    private Long replyToUserId;

    /**
     * 评论内容
     */
    @NotBlank(message = "评论内容不能为空")
    private String content;
}
