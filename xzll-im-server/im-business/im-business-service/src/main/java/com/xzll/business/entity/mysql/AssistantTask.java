package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * IM消息助手任务表（第12章 CH12-A）。
 *
 * 状态归属（开发方案 §5.1）：本表是用户可见任务状态的权威；Python 侧作业执行状态
 * 存 AI Mongo，通过 {@code id}（taskId）关联，不共享数据库表。
 * 待办候选生成成功不等于待办已创建；Python 执行完成与 Java 发布完成也分别记录。
 */
@Data
@TableName("im_assistant_task")
public class AssistantTask implements Serializable {

    private static final long serialVersionUID = 1L;

    /** 任务状态 */
    public static final String STATUS_ACCEPTED = "ACCEPTED";
    public static final String STATUS_RUNNING = "RUNNING";
    public static final String STATUS_SUCCEEDED = "SUCCEEDED";
    public static final String STATUS_FAILED = "FAILED";
    public static final String STATUS_CANCELLED = "CANCELLED";

    /** 派发状态（补偿扫描依据） */
    public static final String DISPATCH_PENDING = "PENDING";
    public static final String DISPATCH_DISPATCHED = "DISPATCHED";
    public static final String DISPATCH_FAILED = "FAILED";

    /** 会话类型 */
    public static final String CHAT_TYPE_C2C = "C2C";
    public static final String CHAT_TYPE_GROUP = "GROUP";

    @TableId(type = IdType.INPUT)
    private Long id;

    /** 客户端幂等键（同用户同键复用已有任务） */
    private String clientRequestId;

    /** 发起用户（服务端从认证上下文取） */
    private String userId;

    private String chatId;

    /** C2C / GROUP */
    private String chatType;

    /** SUMMARY / QUESTION / EXTRACT_TODOS */
    private String taskType;

    /** QUESTION 任务的原始问题 */
    private String question;

    /** 追问历史（JSON 数组字符串，透传 AI 服务） */
    private String historyJson;

    /** 时间范围起点（含） */
    private Long rangeStartMs;

    /** 时间范围终点（不含，左闭右开） */
    private Long rangeEndMs;

    /** 任务开始时确定的消息上界（防止取到任务受理之后的新消息） */
    private Long upperBoundTimeMs;

    private String upperBoundMsgId;

    /** ACCEPTED/RUNNING/SUCCEEDED/FAILED/CANCELLED */
    private String status;

    private String errorCode;

    private String errorMsg;

    /** 最终结果（结构随任务类型） */
    private String resultJson;

    /** 模型用量（供应商未返回则未知，不编造） */
    private String usageJson;

    private String modelName;

    /** 最近接受的执行代次（回调校验用） */
    private Integer generation;

    /** PERSONAL / GROUP_PUBLIC（D 批群回答） */
    private String mode;

    public static final String CHAT_MODE_PERSONAL = "PERSONAL";
    public static final String CHAT_MODE_GROUP_PUBLIC = "GROUP_PUBLIC";

    /** 群回答稳定消息ID（先持久化再发布；重发沿用同一 ID） */
    private String publishMsgId;

    /** 群发布状态：PENDING/PUBLISHED/FAILED */
    private String publishStatus;

    /** PENDING/DISPATCHED/FAILED */
    private String dispatchStatus;

    private Integer dispatchAttempts;

    private LocalDateTime nextDispatchTime;

    private LocalDateTime createdAt;

    private LocalDateTime updatedAt;
}
