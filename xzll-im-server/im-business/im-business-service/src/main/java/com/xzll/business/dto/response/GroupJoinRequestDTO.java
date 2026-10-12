package com.xzll.business.dto.response;

import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-08-25
 * @Description: 群广场入群申请DTO（群主待审列表 / 我的申请）
 */
@Data
public class GroupJoinRequestDTO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 申请ID
     */
    private String requestId;

    /**
     * 目标群ID
     */
    private String groupId;

    /**
     * 群名称（join im_group）
     */
    private String groupName;

    /**
     * 申请人用户ID
     */
    private String userId;

    /**
     * 申请人昵称（join im_user，user_full_name 为空取 user_name）
     */
    private String nickname;

    /**
     * 申请留言（可空）
     */
    private String message;

    /**
     * 状态：0-待审核，1-已同意，2-已拒绝
     */
    private Integer status;

    /**
     * 申请时间
     */
    private LocalDateTime createTime;

    /**
     * 处理时间
     */
    private LocalDateTime handleTime;
}
