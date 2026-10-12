package com.xzll.business.dto.request;

import lombok.Data;

import java.io.Serializable;
import java.util.List;
import java.util.Map;

/**
 * 创建助手任务请求（A 批支持 SUMMARY）。
 * 身份不在此处：userId 一律由服务端从认证上下文覆盖（开发方案 §5.2）。
 */
@Data
public class AssistantTaskCreateDTO implements Serializable {

    private static final long serialVersionUID = 1L;

    /** 客户端幂等键（同用户同键复用已有任务） */
    private String clientRequestId;

    private String chatId;

    /** 检索范围（M3，可空=默认 CHAT）：CHAT=单会话；ALL=跨会话聚合
     * （chatId 置空，授权集合=本人 PERSONAL ACTIVE + 我所在群 GROUP_PUBLIC ACTIVE，现算） */
    private String scope;

    /** SUMMARY / QUESTION / EXTRACT_TODOS */
    private String taskType;

    /** QUESTION 必填：用户问题 */
    private String question;

    /** QUESTION 追问上下文（面板内助手会话历史，仅透传给 AI 服务，最多 6 轮） */
    private List<Map<String, Object>> history;

    /** 时间范围起点（含） */
    private Long rangeStartMs;

    /** 时间范围终点（不含，左闭右开） */
    private Long rangeEndMs;
}
