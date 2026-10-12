package com.xzll.business.service;

import com.xzll.business.dto.request.AssistantTaskCreateDTO;
import com.xzll.business.dto.response.AssistantTaskVO;
import com.xzll.common.pojo.base.WebBaseResponse;

/**
 * IM消息助手任务服务（A 批：个人总结）。
 */
public interface AssistantTaskService {

    /** 创建任务（幂等：同用户同 clientRequestId 复用已有任务） */
    WebBaseResponse<AssistantTaskVO> createTask(String userId, AssistantTaskCreateDTO dto);

    /** 查询任务（仅发起人可见） */
    WebBaseResponse<AssistantTaskVO> getTask(String userId, String taskId);

    /** 取消任务（仅发起人；尽力通知 Python，不删除用户数据） */
    WebBaseResponse<AssistantTaskVO> cancelTask(String userId, String taskId);

    /**
     * 本人助手历史（E-UX，2026-10-07）：面板打开即铺出之前的问答与总结，
     * 不再"打开就是空白"。仅本人任务、仅 SUCCEEDED，按时间倒序取最近 N 条。
     */
    WebBaseResponse<java.util.List<AssistantTaskVO>> history(String userId, String chatId, Integer limit);

    /** Python 完成/失败回调（内部接口，调用方需通过 AI 服务密钥校验） */
    WebBaseResponse<Boolean> handleCallback(String taskId, com.fasterxml.jackson.databind.JsonNode body);

    /** 派发补偿：扫描待派发任务重投（同一 taskId，幂等） */
    void dispatchPendingTasks();

    /** 挂起恢复：RUNNING 超时未终态的任务按 taskId 向 Python 补查结果 */
    void recoverStuckTasks();

    /**
     * 群内@助手触发建任务（D 批）：落库且命中结构化提及后调用。
     * 同一触发消息只建一个任务（唯一键=触发消息ID，重复事件不新建）；幂等提交给 Python。
     */
    void createGroupMentionTask(String groupId, String chatId, String botUserId,
                                String senderUserId, String msgContent, String triggerMsgId,
                                long groupEnabledAtMs);
}
