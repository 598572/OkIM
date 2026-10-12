import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';

/// 重试成功后，把服务端回执合并回**原消息**（PP-082，纯函数便于钉测）。
///
/// **问题**：`IMSDKManager.retryMessage` 成功分支 `new ChatMessage(...)` 拼了一个「壳」——
/// `type: 0`、`chatId: ''`、`toUserId: ''`（SDK 的 resendMessage 回调只回传
/// clientMsgId + content，serverMsgId 恒 null）。调用方原先直接
/// `messages[idx] = sentMessage`，于是图片/语音/文件消息重试后退化成文本气泡，
/// 正文变成原始 JSON（如 `{"filePath":...}`），要重进会话才恢复。
///
/// **改法**：以原消息为底 `copyWith`，只并入服务端给的 id/正文——
/// 与正常发送路径 `_handleSendCallback` 用 `message.copyWith(...)` 的写法一致。
ChatMessage mergeRetriedMessage(
  ChatMessage original,
  ChatMessage ack, {
  DateTime? timestamp,
}) {
  return original.copyWith(
    // 服务端回执里的 id 覆盖原值；回调没给就保留原值（原先会被写成空串）
    clientMsgId: ack.clientMsgId.isNotEmpty
        ? ack.clientMsgId
        : original.clientMsgId,
    msgId: ack.msgId.isNotEmpty ? ack.msgId : original.msgId,
    // 正文只在服务端真的回了内容时覆盖（壳里的 content 可能为空）
    content: ack.content.isNotEmpty ? ack.content : original.content,
    // 状态沿用回执：重试成功后的终态由上层决定（真实路径为 sending，
    // 单测 mock 的 ack 带 serverReceived）——这里不能拿 original 的 sending 覆盖它
    status: ack.status,
    timestamp: timestamp ?? original.timestamp,
  );
}
