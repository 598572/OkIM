package com.xzll.console.group.vo;

import lombok.Data;

import java.io.Serializable;

/**
 * @Author: hzz
 * @Date: 2026/08/31
 * @Description: 群成员VO
 */
@Data
public class GroupMemberVO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 用户ID
     */
    private String userId;

    /**
     * 用户账号
     */
    private String userName;

    /**
     * 用户全称（昵称）
     */
    private String userFullName;

    /**
     * 用户头像（Base64 短码，原样返回，前端处理）
     */
    private String headImage;

    /**
     * 成员角色：1-群主，2-管理员，3-普通成员
     */
    private Integer memberRole;

    /**
     * 成员角色描述：1-群主，2-管理员，3-普通
     */
    private String memberRoleDesc;

    /**
     * 禁言标识：0-未禁言，1-已禁言
     */
    private Integer muteFlag;

    /**
     * 群昵称
     */
    private String nickname;

    /**
     * 加入时间（毫秒时间戳）
     */
    private Long joinTime;
}
