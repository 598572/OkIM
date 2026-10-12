package com.xzll.business.service;

/**
 * ch08批D(P04)：会话元数据批量更新项（群聊离线成员扇出用）。
 *
 * @param userId      接收方用户ID
 * @param chatId      会话ID
 * @param msgId       最新消息ID
 * @param fromUserId  发送方ID
 * @param timestamp   消息时间戳
 * @param incrUnread  是否递增未读（通话终态 noUnread 名单内成员为 false）
 */
public record ChatMetaUpdate(String userId, String chatId, String msgId,
                             String fromUserId, long timestamp, boolean incrUnread) {
}
