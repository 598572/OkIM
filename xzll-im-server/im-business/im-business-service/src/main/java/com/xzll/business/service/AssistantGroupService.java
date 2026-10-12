package com.xzll.business.service;

import com.xzll.common.pojo.base.WebBaseResponse;

/**
 * 群助手服务（CH12-D）：启用/停用、结构化提及触发、群回答发布。
 */
public interface AssistantGroupService {

    /** 群主/管理员启用群助手（建立机器人成员关系 + 群公开索引授权） */
    WebBaseResponse<Object> enable(String userId, String groupId);

    /** 群主/管理员停用（停用后不受理新请求，撤销群公开授权并安排删除索引） */
    WebBaseResponse<Object> disable(String userId, String groupId);

    /** 查询群助手状态 */
    WebBaseResponse<Object> status(String groupId);

    /**
     * 落库后提及触发检查（由群消息消费者调用，内部吞异常不阻断主链路）。
     * 只认结构化提及命中机器人用户ID；机器人自己的回复不触发。
     */
    void handleGroupMention(String chatId, String groupId, String senderUserId,
                            String msgContent, String msgId, java.util.List<String> atUserIds);
}
