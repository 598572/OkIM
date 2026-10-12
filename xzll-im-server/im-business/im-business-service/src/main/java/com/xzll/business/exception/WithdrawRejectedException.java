package com.xzll.business.exception;

/**
 * SEC-18 纵深(3c)：撤回被消费端校验拒绝（归属/时间窗不满足）。
 * 与 {@link MsgNotInsertedException}（可重试）相对——本异常为<b>不可重试的终态拒绝</b>，
 * 消费方（C2CClientWithdrawMsgHandler）应捕获后正常 ack（log.warn + return），
 * 防止毒消息无限重试。
 */
public class WithdrawRejectedException extends RuntimeException {

    public WithdrawRejectedException(String message) {
        super(message);
    }
}
