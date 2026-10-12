package com.xzll.social.dto;

import lombok.Data;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 发布动态请求参数
 */
@Data
public class CreatePostAO {

    /**
     * 动态内容
     */
    @NotBlank(message = "动态内容不能为空")
    private String content;

    /**
     * 所属圈子ID（可选，不传则为公开动态）
     */
    private Long circleId;

    /**
     * 动态类型：0-图文，1-纯文字，2-语音
     */
    @NotNull(message = "动态类型不能为空")
    private Integer postType;

    /**
     * 可见性：0-仅好友可见（默认），1-公开（不传默认仅好友可见）
     */
    private Integer visibility;

    /**
     * 媒体资源URL列表（图片/视频）
     */
    private List<String> mediaUrls;

    /**
     * 语音文件URL
     */
    private String voiceUrl;

    /**
     * 语音时长（秒）
     */
    private Integer voiceDuration;
}
