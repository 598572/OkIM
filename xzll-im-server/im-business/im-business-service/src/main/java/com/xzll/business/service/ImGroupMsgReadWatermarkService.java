package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImGroupMemberReadWatermark;

import java.util.List;

/**
 * 群消息已读水位线服务（feat-group-read-count）。
 *
 * 以水位线集合为唯一真相，支撑「已读人数」与「已读/未读名单」两种查询。
 * 客户端不本地计数（design.md：已读数据以服务端为准）。
 */
public interface ImGroupMsgReadWatermarkService {

    /**
     * upsert 水位线（$max，只增不减）。成员进群聊页上报 lastReadMsgId 时调用。
     *
     * @param groupId       群ID
     * @param userId        阅读者ID
     * @param lastReadMsgId 已读到的最后一条消息 msgId（雪花ID）
     */
    void upsertWatermark(String groupId, String userId, long lastReadMsgId);

    /**
     * 统计某条群消息的已读人数（排除发送者自己——自己发的消息不算自己已读）。
     *
     * @param groupId        群ID
     * @param msgId          目标消息 msgId（数值）
     * @param excludeUserId  排除的 userId（消息发送者），可为 null
     * @return 已读人数
     */
    long countReadByMsgId(String groupId, long msgId, String excludeUserId);

    /**
     * 查某条群消息的已读成员 userId 列表（排除发送者自己）。
     *
     * @param groupId        群ID
     * @param msgId          目标消息 msgId（数值）
     * @param excludeUserId  排除的 userId（消息发送者），可为 null
     * @return 已读成员 userId 列表
     */
    List<String> findReadUserIds(String groupId, long msgId, String excludeUserId);

    /**
     * 查整群所有成员的水位线。群历史接口批量算每条消息 readCount 时用（避免 N+1 查询）。
     *
     * @param groupId 群ID
     * @return 水位线列表
     */
    List<ImGroupMemberReadWatermark> findByGroupId(String groupId);

    /**
     * 成员退群/被踢时移除该成员的已读水位线缓存（Mongo 水位线保留，
     * 与现有「已读数不过期」语义一致；缓存移除避免退群成员继续计入）。
     *
     * @param groupId 群ID
     * @param userId  成员ID
     */
    void removeMemberWatermark(String groupId, String userId);

    /**
     * 群解散时删除整群已读水位线缓存。
     *
     * @param groupId 群ID
     */
    void removeGroupWatermarks(String groupId);

    /**
     * 从已查出的水位线列表（内存）算某条消息的已读人数（排除发送者）。
     * 群历史接口批量算每条消息 readCount 时用：先 findByGroupId 取整群水位线，
     * 再对每条消息调本方法，避免 N+1 查询。
     *
     * @param watermarks    整群水位线（findByGroupId 的结果）
     * @param msgId         目标消息 msgId（数值）
     * @param excludeUserId 排除的 userId（消息发送者），可为 null
     * @return 已读人数
     */
    long countReadFromWatermarks(List<ImGroupMemberReadWatermark> watermarks, long msgId, String excludeUserId);
}
