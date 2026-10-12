package com.xzll.business.dto.request;

import lombok.Data;

/**
 * 逐条转发请求DTO
 * 对标微信：选择一条消息 -> 原样转发到另一个会话
 *
 * 客户端契约（xzll-im-flutter-client/lib/api/user_api.dart forwardMessage）：
 * body = { msgId, targetChatId, chatType }
 * 不传 sourceChatId，服务端按 msgId 反查源会话。
 */
@Data
public class MessageForwardRequest {

    /**
     * 原始消息ID（雪花ID）。
     * 必须用 Long 接收：19 位雪花 ID 超过 double 安全整数，若声明为 String，
     * Jackson 会把 JSON number 先转 double 再 toString（实测变成
     * "2.0870121169578476E18"），导致按 msgId 查源消息永远“源消息不存在”。
     * Long 对 JSON number 与 string("208...") 都能精确解析。
     */
    private Long msgId;

    /** 目标会话ID（C2C格式: {bizType}-1-{smallUserId}-{bigUserId}） */
    private String targetChatId;

    /** 会话类型: 1=C2C, 2=群聊（当前仅支持 1） */
    private Integer chatType;
}
