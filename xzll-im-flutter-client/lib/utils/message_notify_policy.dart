import 'package:xzll_im_flutter_client/models/enum/message_type.dart';

/// 消息提醒决策方式
enum MessageNotifyKind {
  /// 前台 in-app 横幅提醒（Get.snackbar）
  inAppBanner,

  /// 不提醒
  suppressed,
}

/// 收到一条消息后的提醒决策结果
class MessageNotifyDecision {
  final MessageNotifyKind kind;

  /// 横幅/通知标题（发送者展示名）
  final String title;

  /// 横幅/通知正文（消息摘要，如 "[图片]" 或文本内容片段）
  final String body;

  const MessageNotifyDecision({
    required this.kind,
    required this.title,
    required this.body,
  });

  /// 哨兵：不提醒
  static const MessageNotifyDecision suppressed = MessageNotifyDecision(
    kind: MessageNotifyKind.suppressed,
    title: '',
    body: '',
  );

  @override
  String toString() =>
      'MessageNotifyDecision(kind=$kind, title=$title, body=$body)';
}

/// 判定收到一条 IM 消息后应该以何种方式提醒用户。
///
/// 业务规则（对齐 spec "收到消息有明确提醒"）：
/// 1. 自己发的消息 → suppressed（fromUserId == currentUserId）
/// 2. 系统(9)/撤回(10)消息 → suppressed（撤回由会话内 UI 处理，系统消息弹窗无意义）
/// 3. 当前正在查看的会话消息 → suppressed（用户已在看）
/// 4. 应用在后台 → suppressed（当前仅前台 in-app banner；后台依赖图标 badge
///    与远程推送兜底，本地系统通知受限于通知层统一问题暂未接入）
/// 5. 其余前台消息 → inAppBanner
///
/// 纯函数：所有依赖通过参数注入，无 IO/响应式依赖，可独立单测。
MessageNotifyDecision decideMessageNotification({
  required int messageType,
  required String fromUserId,
  required String currentUserId,
  required String chatId,
  required String currentOpenChatId,
  required bool isAppForeground,
  required bool isConversationMuted,
  String? senderName,
  String? contentText,
}) {
  // 1. 自己发的：不提醒
  if (fromUserId == currentUserId) {
    return MessageNotifyDecision.suppressed;
  }

  // 2. 系统/撤回消息：不提醒
  if (messageType == MessageType.system.code ||
      messageType == MessageType.recall.code) {
    return MessageNotifyDecision.suppressed;
  }

  // 3. 当前会话已打开：不提醒（用户已在看）
  if (chatId == currentOpenChatId && currentOpenChatId.isNotEmpty) {
    return MessageNotifyDecision.suppressed;
  }

  // 4. 后台：暂不弹（依赖图标 badge + 远程推送兜底）
  if (!isAppForeground) {
    return MessageNotifyDecision.suppressed;
  }

  // 5. 免打扰会话：不弹横幅
  if (isConversationMuted) {
    return MessageNotifyDecision.suppressed;
  }

  // 6. 前台 in-app banner
  final title = (senderName != null && senderName.isNotEmpty)
      ? senderName
      : fromUserId;
  final body = MessageType.getSummary(messageType, content: contentText);
  return MessageNotifyDecision(
    kind: MessageNotifyKind.inAppBanner,
    title: title,
    body: body,
  );
}
