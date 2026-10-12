package com.xzll.common.pojo.request;

import lombok.Data;

import java.io.Serializable;

/**
 * 单人禁言请求AO（feat-group-permissions 批次3）
 */
@Data
public class MuteMemberAO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 群组ID
     */
    private String groupId;

    /**
     * 目标成员ID
     */
    private String userId;

    /**
     * 禁言标识：0-解禁，1-禁言
     */
    private Integer muteFlag;

    /**
     * 操作人ID（群主或管理员，token 派生）
     */
    private String operatorId;
}
