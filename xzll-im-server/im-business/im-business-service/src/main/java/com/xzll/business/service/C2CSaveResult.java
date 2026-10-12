package com.xzll.business.service;

/**
 * ch08批B1(R03)：C2C 消息保存三态结果。
 *
 * 取代 boolean 的原因：MQ 重复消费（批量重放/RECONSUME）下，
 * "已存在"与"本次插入"必须区分——已存在时 handler 跳过会话元数据更新等
 * 有状态副作用，只补发幂等安全的 ACK；失败时抛 MsgPersistFailedException 转重试。
 */
public enum C2CSaveResult {

    /** 本次消费完成首次插入，需执行完整后续链路（元数据/ACK/推送） */
    INSERTED,

    /** 文档已存在（_id=chatId_msgId 命中 DuplicateKey），幂等重复：跳过有状态副作用，仅补幂等动作 */
    ALREADY_EXISTS,

    /** 持久化失败，调用方必须抛 MsgPersistFailedException 转 MQ 重试 */
    FAILED;

    /**
     * 保存是否达到"消息已可靠落库"语义（含幂等重复——文档已在，即已落库）。
     */
    public boolean isPersisted() {
        return this == INSERTED || this == ALREADY_EXISTS;
    }

    /**
     * 是否为本消费首次插入（决定是否执行会话元数据更新等有状态副作用）。
     */
    public boolean isFirstInsert() {
        return this == INSERTED;
    }
}
