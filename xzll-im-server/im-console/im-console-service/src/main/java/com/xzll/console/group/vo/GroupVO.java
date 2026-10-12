package com.xzll.console.group.vo;

import com.fasterxml.jackson.annotation.JsonFormat;
import lombok.Data;

import java.io.Serializable;
import java.util.Date;

/**
 * @Author: hzz
 * @Date: 2026/08/31
 * @Description: 群列表/详情VO
 */
@Data
public class GroupVO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 群组ID
     */
    private String groupId;

    /**
     * 群名称
     */
    private String groupName;

    /**
     * 群头像
     */
    private String groupAvatar;

    /**
     * 群描述
     */
    private String groupDesc;

    /**
     * 群公告
     */
    private String notice;

    /**
     * 群主ID
     */
    private String ownerId;

    /**
     * 群主昵称（im_user.user_full_name）
     */
    private String ownerName;

    /**
     * 群主头像（Base64 短码，原样返回）
     */
    private String ownerAvatar;

    /**
     * 当前成员数
     */
    private Integer currentCount;

    /**
     * 最大成员数
     */
    private Integer maxMemberCount;

    /**
     * 群类型：1-普通群，2-企业群
     */
    private Integer groupType;

    /**
     * 全员禁言：0-关闭，1-开启
     */
    private Integer allMuted;

    /**
     * 状态：1-正常，2-已解散
     */
    private Integer status;

    /**
     * 状态描述：1-正常，2-已解散
     */
    private String statusDesc;

    /**
     * 创建时间
     */
    @JsonFormat(pattern = "yyyy-MM-dd HH:mm:ss")
    private Date createTime;
}
