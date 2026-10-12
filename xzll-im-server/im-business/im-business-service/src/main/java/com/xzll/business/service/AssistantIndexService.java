package com.xzll.business.service;

import com.xzll.business.entity.mysql.AssistantIndexGrant;

/**
 * 消息助手索引服务（CH12-B）：授权生命周期、待索引标记、索引作业派发与取数。
 */
public interface AssistantIndexService {

    /** 用户首次对当前会话使用个人助手时调用：无授权则创建并登记回填作业 */
    AssistantIndexGrant ensurePersonalGrant(String userId, String chatId, String chatType);

    /** 消息落库后通知：为该会话的所有有效授权登记待索引标记 */
    void handleNotify(String chatId, String chatType, String msgId, Long msgCreateTime, long version);

    /** 消息撤回/删除：登记墓碑标记（取数时返回失效项，Python 删除对应向量） */
    void handleInvalidate(String chatId, String chatType, String msgId, Long msgCreateTime, long version);

    /** 调度：把有待索引标记/待派发索引作业的授权投递给 Python */
    void dispatchPendingIndexWork();

    /** 撤销授权（群停用/权限失效时）：停止取数并安排删除该授权下的索引 */
    void revokeGrant(Long grantId, String reason);

    /** 查询群公开授权ID（D 批：群任务提交携带），不存在或已撤销返回 null */
    String getActiveGroupGrantId(String chatId);

    /** 取数是否允许（授权存在且 ACTIVE） */
    boolean isGrantActive(Long grantId);
}
