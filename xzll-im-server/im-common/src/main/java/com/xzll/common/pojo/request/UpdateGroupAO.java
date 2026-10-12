package com.xzll.common.pojo.request;

import lombok.Data;

import java.io.Serializable;

/**
 * @Author: hzz
 * @Date: 2026-08-07
 * @Description: 修改群资料请求AO（群名/头像/公告/描述，仅非 null 字段更新）
 */
@Data
public class UpdateGroupAO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 群组ID
     */
    private String groupId;

    /**
     * 群名称（可选）
     */
    private String groupName;

    /**
     * 群头像（可选）
     */
    private String groupAvatar;

    /**
     * 群公告（可选）
     */
    private String notice;

    /**
     * 群描述（可选）
     */
    private String groupDesc;

    /**
     * 操作人ID（由 controller 从 token 写入，防 IDOR）
     */
    private String operatorId;
}
