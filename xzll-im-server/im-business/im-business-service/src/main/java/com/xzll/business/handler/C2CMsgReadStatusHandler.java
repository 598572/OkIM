package com.xzll.business.handler;

import com.xzll.business.service.ImC2CMsgRecordService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

/**
 * C2C消息已读状态处理器
 * 处理水位线已读回执：按 lastReadMsgId 批量标记已读（MongoDB）
 *
 * 注：历史曾双写 MySQL（MsgReadStatusService.markAsRead），但其操作的表 im_c2c_msg 不存在
 * （分表方案已废弃，实际从未有此表），每次必报 BadSqlGrammarException。现统一走 MongoDB。
 * 未读数走 Redis（UnreadCountService），已读推送走 im-connect（ReadReceiptProtoStrategyImpl）。
 *
 * @author xzll
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class C2CMsgReadStatusHandler {

    private final ImC2CMsgRecordService imC2CMsgRecordService;

    private final com.xzll.business.service.impl.ChatReadWatermarkService chatReadWatermarkService;

    /**
     * 处理已读回执消息（水位线机制）
     *
     * @param msgId    已读到的最后一条消息ID（lastReadMsgId）
     * @param fromUser 发送已读回执的用户ID（阅读者）
     * @param toUser   消息原始发送者ID
     * @param chatId   会话ID
     */
    public void handleReadStatus(String msgId, String fromUser, String toUser, String chatId) {
        try {
            log.info("处理已读回执: msgId={}, fromUser={}, toUser={}, chatId={}", msgId, fromUser, toUser, chatId);

            // ch08批B1审查(P1-1)：先写服务端已读水位（Lua 只升不降）——"已读先于插入"时
            // 插入侧按水位落初始 READED，闭环无竞态；再做存量水位线批量更新
            chatReadWatermarkService.recordWatermark(chatId, fromUser, msgId);

            // 水位线批量更新已读状态：chatId 下 msgId <= lastReadMsgId 的消息全部置已读（MongoDB）
            long mongoUpdated = imC2CMsgRecordService.batchUpdateReadStatus(chatId, msgId);
            log.info("标记已读完成: msgId={}, 更新条数={}", msgId, mongoUpdated);

            // 推送已由 im-connect 的 ReadReceiptProtoStrategyImpl 通过 ReadReceiptPush 处理，此处不重复推送
        } catch (Exception e) {
            log.error("处理已读回执异常: msgId={}, fromUser={}, error={}", msgId, fromUser, e.getMessage(), e);
        }
    }
}
