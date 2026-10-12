package com.xzll.business.service;

/**
 * 群系统消息广播服务（feat-group-permissions 2.2 基础设施）。
 *
 * 复用 GROUP_SEND_MSG(100) + msgFormat=9 通路，向全员广播系统消息
 * （禁言/解禁/全员禁言开关/转让群主）。经 RocketMQ→im-connect→WS 推全员，
 * 客户端收到 msgFormat=9 触发 loadGroupInfo+loadGroupMembers 刷新权限态。零新协议。
 *
 * 独立成 service 是为避免 ImGroupServiceImpl 与 GroupMemberServiceImpl 互相注入造成循环依赖。
 */
public interface GroupSystemMsgService {

    /**
     * 向群全员广播一条系统消息。
     *
     * @param groupId 群ID
     * @param content 系统消息文本（如 "X 已被管理员禁言"）
     * @return MQ 是否发送成功
     */
    boolean sendSystemMessage(String groupId, String content);
}
