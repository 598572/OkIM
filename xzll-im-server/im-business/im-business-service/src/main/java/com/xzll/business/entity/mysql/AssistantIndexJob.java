package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 索引作业（indexJobId）：绑定授权的取数任务（开发方案 §7.1）。
 * 回填（BACKFILL）/实时（REALTIME）/失效（INVALIDATE）都由 Java 创建，
 * Python 用作业ID调用专用取数接口，不能自选会话。
 */
@Data
@TableName("im_assistant_index_job")
public class AssistantIndexJob implements Serializable {

    private static final long serialVersionUID = 1L;

    public static final String TYPE_BACKFILL = "BACKFILL";
    public static final String TYPE_REALTIME = "REALTIME";
    public static final String TYPE_INVALIDATE = "INVALIDATE";

    public static final String STATUS_PENDING = "PENDING";
    public static final String STATUS_RUNNING = "RUNNING";
    public static final String STATUS_SUCCEEDED = "SUCCEEDED";
    public static final String STATUS_FAILED = "FAILED";

    @TableId(type = IdType.INPUT)
    private Long id;

    private Long grantId;

    /** BACKFILL / REALTIME / INVALIDATE */
    private String jobType;

    private String status;

    private Integer dispatchAttempts;

    private LocalDateTime nextDispatchTime;

    /** 已索引条数（Python 回报） */
    private Integer indexedCount;

    private String errorMsg;

    private LocalDateTime createdAt;

    private LocalDateTime updatedAt;
}
