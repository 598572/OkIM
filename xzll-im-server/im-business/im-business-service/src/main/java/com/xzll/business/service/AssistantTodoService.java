package com.xzll.business.service;

import com.xzll.common.pojo.base.WebBaseResponse;

/**
 * 个人待办服务（CH12-C）：候选确认保存、查询、完成/取消。
 */
public interface AssistantTodoService {

    /** 确认保存候选（幂等：同任务同草稿重复确认返回已有记录；编辑后内容不同则保留原记录并提示冲突） */
    WebBaseResponse<Object> confirm(String userId, com.fasterxml.jackson.databind.JsonNode body);

    /** 查询个人待办列表（仅本人） */
    WebBaseResponse<Object> list(String userId, String status);

    /**
     * 待办状态变更/编辑（M1-c，仅本人）。
     * action: DONE=完成 / CANCELLED=忽略 / REOPEN=撤销回待办 / EDIT=编辑事项文本。
     * 合法流转 OPEN→DONE、OPEN→CANCELLED、DONE/CANCELLED→OPEN；
     * 重复提交落在同一状态视为幂等成功；跨状态非法流转返回明确错误。
     */
    WebBaseResponse<Object> update(String userId, com.fasterxml.jackson.databind.JsonNode body);
}
