package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 个人待办（CH12-C）：用户在面板确认后才落库；同一候选重复确认只产生一条（幂等键 task+draft）。
 */
@Data
@TableName("im_assistant_todo")
public class AssistantTodo implements Serializable {

    private static final long serialVersionUID = 1L;

    public static final String STATUS_OPEN = "OPEN";
    public static final String STATUS_DONE = "DONE";
    public static final String STATUS_CANCELLED = "CANCELLED";

    @TableId(type = IdType.INPUT)
    private Long id;

    private String userId;

    /** 来源任务（候选抽取任务） */
    private Long taskId;

    /** 候选草稿ID（Python 生成） */
    private String draftId;

    /** 草稿内容哈希（同候选重复确认幂等判定） */
    private String contentHash;

    /** 事项（用户确认后的内容） */
    private String item;

    /** 负责人依据（无明确负责人则空，不补写） */
    private String ownerEvidence;

    /** 期限毫秒（无明确期限为 NULL，不补写） */
    private Long deadlineMs;

    /** 依据原消息ID */
    private String evidenceMsgId;

    private String status;

    private LocalDateTime createdAt;

    private LocalDateTime updatedAt;
}
