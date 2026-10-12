package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 群助手启用配置（CH12-D）：群主/管理员启用后建立机器人成员关系与群公开索引授权。
 */
@Data
@TableName("im_assistant_group_config")
public class AssistantGroupConfig implements Serializable {

    private static final long serialVersionUID = 1L;

    @TableId(type = IdType.INPUT)
    private Long id;

    private String groupId;

    /** 0-停用 1-启用 */
    private Integer enabled;

    private String enabledBy;

    private String botUserId;

    /** 启用时间（群公开索引可见下界） */
    private Long enabledAtMs;

    private LocalDateTime disabledAt;

    private LocalDateTime createdAt;

    private LocalDateTime updatedAt;
}
