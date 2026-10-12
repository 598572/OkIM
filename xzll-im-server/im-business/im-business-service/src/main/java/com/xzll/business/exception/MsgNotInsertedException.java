package com.xzll.business.exception;

/**
 * 消息尚未落库（消费到"更新类"事件但对应消息文档还不存在）。
 *
 * 并发消费语义下（C2C topic 同时承载插入与状态更新事件），状态更新事件可能先于
 * 插入事件被消费线程处理。该异常由 im-common 的 ClusterConsumerEventHandler 捕获后
 * 返回 RECONSUME_LATER，消息将带退避重试，直至插入事件落地后再成功更新。
 * 顺序消费时期该竞态被队列串行掩盖（插入与更新同 key 同队列），切并发后必须显式处理。
 */
public class MsgNotInsertedException extends RuntimeException {

    public MsgNotInsertedException(String message) {
        super(message);
    }
}
