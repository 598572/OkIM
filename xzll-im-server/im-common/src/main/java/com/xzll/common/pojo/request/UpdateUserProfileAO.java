package com.xzll.common.pojo.request;

import lombok.Data;

/**
 * 更新用户个人信息请求参数
 */
@Data
public class UpdateUserProfileAO {
    
    /**
     * 用户ID（必填）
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
     * 性别：0女，1男，-1未知
     */
    private Integer sex;
    
    /**
     * 头像URL
     */
    private String headImage;

    /**
     * 朋友圈封面图URL（null=不更新，空串=清空恢复默认）
     */
    private String momentsCoverUrl;

    /**
     * 个性签名（null=不更新，空串=清空）
     */
    private String personSign;

    /**
     * 手动状态 0在线/1忙碌/2睡觉/3追剧中/4学习中/5离线（null=不更新，0=在线是有效值必须落库）
     */
    private Integer userStatus;
}
