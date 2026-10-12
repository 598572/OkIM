package com.xzll.common.pojo.request;

import lombok.Getter;
import lombok.Setter;
import lombok.experimental.Accessors;

/**
 * 已读回执 MQ 事件数据
 * 水位线机制：客户端发送 lastReadMsgId，服务端按 msgId <= lastReadMsgId 批量标记已读
 */
@Setter
@Getter
@Accessors(chain = true)
public class ReadReceiptAO {

    /**
     * 会话ID（格式：100-1-smallUid-bigUid 或 100-2-groupId）
     */
    private String chatId;

    /**
     * 发送已读回执的用户ID（即阅读者）
     */
    private String fromUserId;

    /**
     * 消息原始发送者ID（C2C为对方userId，群聊为groupId）
     */
    private String toUserId;

    /**
     * 最后已读消息的服务端ID（雪花ID）
     */
    private String lastReadMsgId;

    /**
     * 会话类型：1=C2C单聊，2=群聊
     */
    private Integer chatType;
}
