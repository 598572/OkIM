package com.xzll.common.pojo.request.base;


import com.xzll.common.pojo.base.ImBaseRequest;
import lombok.Getter;
import lombok.Setter;

import java.io.Serializable;

/**
 * @Author: hzz
 * @Date: 2022/1/18 18:09:06
 * @Description: 客户端发送消息-消息体基本属性抽取：所有【客户端】向《服务端》发的body 都继承于此 且后缀均为  AO ！
 */
@Getter
@Setter
public class CommonMsgAO implements Serializable {

    private static final long serialVersionUID = -1L;

    private String msgId;

    private String url;

    private Long msgCreateTime;

    private String chatId;

    /**
     * 引用回复 - 被引用消息ID（雪花字符串）
     * fix-chat-write-feedback §3：上行 reply_info 透传到存储/下行，接收端展示引用摘要。
     */
    private String replyToMsgId;
    /** 引用回复 - 被引用消息内容摘要（前50字） */
    private String replyToContent;
    /** 引用回复 - 被引用消息发送者ID（雪花字符串） */
    private String replyToUserId;
    /** 引用回复 - 被引用消息发送者昵称 */
    private String replyToNickname;

}
