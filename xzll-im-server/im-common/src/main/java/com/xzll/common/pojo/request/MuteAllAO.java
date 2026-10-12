package com.xzll.common.pojo.request;

import lombok.Data;

import java.io.Serializable;

/**
 * 全员禁言开关请求AO（feat-group-permissions 批次4）
 */
@Data
public class MuteAllAO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 群组ID
     */
    private String groupId;

    /**
     * 全员禁言：0-关闭，1-开启
     */
    private Integer allMuted;

    /**
     * 操作人ID（群主或管理员，token 派生）
     */
    private String operatorId;
}
