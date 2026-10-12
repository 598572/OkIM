package com.xzll.connect.service;

import com.xzll.common.pojo.request.C2CSendMsgAO;

/**
 * C2C消息重试服务接口
 * 使用Redis ZSet实现延迟队列，定时任务扫描到期消息
 *
 * ps: 此机制是消息可靠性重要一环！提供了服务端消息重推的机制
 *
 * @Author: hzz
 * @Date: 2025-11-14
 */
public interface C2CMsgRetryService {

    /**
     * 添加消息到延迟队列（等待客户端ACK）
     * 使用Lua脚本保证原子性：同时添加到ZSet和Hash
     * 在C2CMsgSendProtoStrategyImpl.exchange中调用
     *
     * @param packet 消息数据
     */
    void addToRetryQueue(C2CSendMsgAO packet);

    /**
     * ch08 v13：登记批量化 + 推送回调（R09 保序版）。
     * 登记进入缓冲，~50ms 批刷一次批量 Lua；afterRegistered 在登记确认落库后才执行——
     * 本地推送必须经此回调触发，保证"先登记后推送"（推送后 dack 的删除必然晚于登记，
     * 不会空删）。afterRegistered 为 null 表示无推送步骤（兜底登记/心跳异常场景）。
     *
     * @param packet          消息数据
     * @param afterRegistered 登记确认后的推送回调（可为 null）
     */
    void addToRetryQueueBatched(C2CSendMsgAO packet, Runnable afterRegistered);

    /**
     * 从延迟队列删除消息（收到客户端ACK时）
     * 使用Lua脚本保证原子性：同时从ZSet和Hash删除
     *
     * @param msgId 服务端消息ID（雪花算法）
     */
    void removeFromRetryQueue(String msgId);
}
