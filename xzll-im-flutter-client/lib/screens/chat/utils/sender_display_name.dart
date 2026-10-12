import 'package:get/get.dart';

/// 消息发送者展示名纯函数。
///
/// 规则（对齐微信/钉钉群聊展示）：
/// 1. 自己 → “我”；
/// 2. 单聊 → 目标用户昵称（缺省 “未知用户”）；
/// 3. 群聊 → 优先群成员昵称映射；未命中时回退 userId，
///    超过 [previewLength] 截断前 N 位，短 ID 原样展示（不越界）。
String senderDisplayName({
  required String userId,
  required String currentUserId,
  required bool isGroupChat,
  required String? targetUserName,
  required Map<String, String> groupMemberNames,
  int previewLength = 8,
}) {
  if (userId == currentUserId) return '我'.tr;
  if (!isGroupChat)
    return (targetUserName == null || targetUserName.isEmpty)
        ? '未知用户'.tr
        : targetUserName;

  final name = groupMemberNames[userId];
  if (name != null && name.isNotEmpty) return name;
  if (userId.isEmpty) return '未知用户'.tr;
  if (userId.length <= previewLength) return userId;
  return userId.substring(0, previewLength);
}

/// push 会话摘要发送者名（CH7W-009）。
///
/// 自己 → 「我」；有服务端昵称（fromNickname）→ 昵称；无 → null。
/// 绝不回退为 userId 前 8 位——摘要构建处对纯数字 ID 不显示前缀。
String? pushSenderName({
  required String fromUserId,
  required String currentUserId,
  String? fromNickname,
}) {
  if (fromUserId == currentUserId) return '我'.tr;
  if (fromNickname != null && fromNickname.isNotEmpty) return fromNickname;
  return null;
}
