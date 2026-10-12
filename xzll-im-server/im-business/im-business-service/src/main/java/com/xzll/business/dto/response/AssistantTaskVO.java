package com.xzll.business.dto.response;

import lombok.Data;

import java.io.Serializable;

/**
 * 助手任务视图（查询/创建返回）。
 */
@Data
public class AssistantTaskVO implements Serializable {

    private static final long serialVersionUID = 1L;

    private String taskId;

    private String status;

    private String taskType;

    private String chatId;

    /** QUESTION 任务的原始问题（历史回看用） */
    private String question;

    private Long rangeStartMs;

    private Long rangeEndMs;

    /** 最终结果（结构随任务类型；进行中为 null） */
    private Object result;

    /** 模型用量（未知为 null，不编造） */
    private Object usage;

    private String modelName;

    private String errorCode;

    private String errorMsg;

    private Long createdAtMs;
}
