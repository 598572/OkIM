package com.xzll.connect.service;

import java.util.List;

/**
 * ch08 批 F（S2 优化）：会话列表写聚合器。
 *
 * 解决的问题：群消息扇出时，每个在线成员每条消息都要一次 chat:list Redis 更新
 * （未读+1/摘要/meta），500人群×100条/s = 5 万成员-更新/s，Redis 命令量成为瓶颈。
 *
 * 方案：按成员聚合 200ms 窗口内的增量（未读计数累加、水位线取最新），
 * 定时用 RBatch 管道一次冲刷。未读语义从"逐条即时"变为"最终一致（≤200ms 延迟）"，
 * 客户端未读数查询/清零行为不变（收发逻辑与查询逻辑保持正确）。
 *
 * 多实例安全：每个 connect 实例只聚合"本机在线成员"的更新，互不干扰。
 */
public interface ChatListAggregator {

    /**
     * 提交一次群消息的会话列表增量（对 userIds 中每个成员：未读+1、摘要/meta 更新为该消息）。
     * 聚合器在窗口期满时批量冲刷到 Redis。
     *
     * @param chatId     会话ID
     * @param msgId      最新消息ID
     * @param fromUserId 发送方ID
     * @param timestamp  消息时间戳
     * @param userIds    接收方列表（不含发送者）
     * @return 实际接收的成员数
     */
    int submitGroupUpdate(String chatId, String msgId, String fromUserId, long timestamp, List<String> userIds);

    /**
     * 已读水位通知（clear_ts 保护）：用户清除未读时调用，丢弃该会话中
     * ts ≤ clearTs 的待结算增量，保证"已读后不再回涨"（对齐原 Lua 语义）。
     */
    void markCleared(String userId, String chatId, long clearTs);
}
