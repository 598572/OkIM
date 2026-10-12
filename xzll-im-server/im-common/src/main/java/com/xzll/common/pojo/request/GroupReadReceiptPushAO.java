package com.xzll.common.pojo.request;

import lombok.Getter;
import lombok.Setter;
import lombok.experimental.Accessors;

import java.util.List;

/**
 * 群已读回执推送事件数据（A1 实时已读）。
 *
 * im-business 落水位线后，算出被本次已读覆盖的消息作者（排除读者本人），
 * 发 cluster 事件（GROUP_READ_RECEIPT_PUSH=152）给 im-connect，
 * im-connect 沿长连接向这些作者的在线连接推 ReadReceiptPush(chatType=2)。
 */
@Setter
@Getter
@Accessors(chain = true)
public class GroupReadReceiptPushAO {

    /**
     * 群ID
     */
    private String groupId;

    /**
     * 阅读者（发送已读回执的用户）
     */
    private String readerUserId;

    /**
     * 最后已读消息的服务端ID（雪花ID）
     */
    private String lastReadMsgId;

    /**
     * 被覆盖消息的作者列表（已排除 reader 与系统消息作者）
     */
    private List<String> senderUserIds;
}
