package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 索引授权（indexGrantId）：索引可见性边界的权威（开发方案 §7.1）。
 * 个人授权绑定用户+会话+可见时间下界；群公开授权绑定群+启用时间（D 批）。
 * 授权在每次原文取数与问答读取时校验；撤销后停止取数并安排删除索引。
 */
@Data
@TableName("im_assistant_index_grant")
public class AssistantIndexGrant implements Serializable {

    private static final long serialVersionUID = 1L;

    public static final String TYPE_PERSONAL = "PERSONAL";
    public static final String TYPE_GROUP_PUBLIC = "GROUP_PUBLIC";
    public static final String STATUS_ACTIVE = "ACTIVE";
    public static final String STATUS_REVOKED = "REVOKED";

    @TableId(type = IdType.INPUT)
    private Long id;

    /** PERSONAL / GROUP_PUBLIC */
    private String grantType;

    /** 个人授权：授权用户 */
    private String userId;

    private String chatId;

    /** C2C / GROUP */
    private String chatType;

    private String status;

    /** 可见时间下界（个人=清空水位；群=启用时间） */
    private Long visibleFromMs;

    /** 已索引水位（消息时间） */
    private Long watermarkTimeMs;

    private String watermarkMsgId;

    private LocalDateTime revokedAt;

    private LocalDateTime createdAt;

    private LocalDateTime updatedAt;
}
