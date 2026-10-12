package com.xzll.social.vo;

import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-08-24
 * @Description: 点赞用户列表响应VO（join 用户昵称头像）
 */
@Data
public class SocialLikeVO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 点赞用户业务ID（12位，im_user.user_id）
     */
    private String userId;

    /**
     * 点赞用户昵称（user_full_name 为空则取 user_name）
     */
    private String nickname;

    /**
     * 点赞用户头像URL
     */
    private String avatar;

    /**
     * 点赞时间
     */
    private LocalDateTime createdAt;
}
