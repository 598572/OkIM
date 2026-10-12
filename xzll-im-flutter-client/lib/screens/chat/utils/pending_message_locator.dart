import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

/// 找**最近一条仍处于「发送中」**的消息下标；没有则返回 -1（PP-083，纯函数便于钉测）。
///
/// **用途**：发送方法的 `catch` 分支要能定位到乐观插入的那条消息并置为失败。
/// 原先 catch 只打日志 + toast，消息状态不回写 → 气泡 spinner 一直转，
/// 要重进会话才由 `_markStaleSendingAsFailed()` 纠正，期间用户没有重试入口。
///
/// **为什么是「最后一条」**：`isSending` 守卫保证同一时刻只有一条在途，
/// 因此最近一条「发送中」就是本次发送尝试的那条（即便更早还有遗留未回写的）。
int lastSendingMessageIndex(List<ChatMessage> messages) {
  for (var i = messages.length - 1; i >= 0; i--) {
    if (messages[i].status == MessageStatus.sending) return i;
  }
  return -1;
}
