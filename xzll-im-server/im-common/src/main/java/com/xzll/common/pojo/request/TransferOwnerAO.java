package com.xzll.common.pojo.request;

import lombok.Data;

import java.io.Serializable;

/**
 * 转让群主请求AO（feat-group-permissions 批次5）
 */
@Data
public class TransferOwnerAO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 群组ID
     */
    private String groupId;

    /**
     * 目标成员ID（受让群主）
     */
    private String targetUserId;

    /**
     * 操作人ID（必须是现任群主，token 派生）
     */
    private String operatorId;
}
