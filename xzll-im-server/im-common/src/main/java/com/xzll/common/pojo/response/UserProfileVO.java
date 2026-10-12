package com.xzll.common.pojo.response;

import lombok.Data;
import java.time.LocalDateTime;

/**
 * 用户个人信息响应对象
 */
@Data
public class UserProfileVO {
    
    /**
     * 用户ID
     */
    private String userId;
    
    /**
     * 用户名/昵称
     */
    private String userName;
    
    /**
     * 用户全名
     */
    private String userFullName;
    
    /**
     * 手机号
     */
    private String phone;
    
    /**
     * 邮箱
     */
    private String email;
    
    /**
     * 用户头像URL
     */
    private String headImage;

    /**
     * 朋友圈封面图URL
     */
    private String momentsCoverUrl;

    /**
     * 个性签名
     */
    private String personSign;

    /**
     * 手动状态 0在线/1忙碌/2睡觉/3追剧中/4学习中/5离线
     */
    private Integer userStatus;

    /**
     * 性别：0女，1男，-1未知
     */
    private Integer sex;
    
    /**
     * 注册时间
     */
    private LocalDateTime registerTime;
    
    /**
     * 最后登录时间
     */
    private LocalDateTime lastLoginTime;
}
