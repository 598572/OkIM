package com.xzll.business.exception;

/**
 * ch08批B1(R01)：消息持久化失败（Mongo 保存/更新返回 false）。
 *
 * handler 捕获到持久化失败后必须抛出本异常，由 im-common 的
 * ClusterConsumerEventHandler 捕获并返回 RECONSUME_LATER，
 * 消息经 MQ 重试直至成功或进入死信队列（%DLQ%消费组），
 * 杜绝"持久化失败仍 CONSUME_SUCCESS → 消息被静默 ACK 永久丢失"。
 */
public class MsgPersistFailedException extends RuntimeException {

    public MsgPersistFailedException(String message) {
        super(message);
    }

    public MsgPersistFailedException(String message, Throwable cause) {
        super(message, cause);
    }
}
