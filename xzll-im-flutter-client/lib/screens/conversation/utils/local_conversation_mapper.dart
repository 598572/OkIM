import 'package:xzll_im_flutter_client/models/domain/conversation.dart';

/// 本地 `conversations` 表行 → [Conversation]（PP-139，纯函数便于钉测）。
///
/// 字段来源见 SDK 建表语句（`xzll_database_manager.dart`）：
/// `userId / targetUserId / chatId / chatType / groupId / groupName /
///  targetUserName / targetUserAvatar（v12 落盘）/
///  lastMessage / lastMsgId / lastMsgTime / lastMsgFormat / unreadCount / atMe`。
///
/// 用途：会话列表首屏**先用本地数据渲染**，服务端回源后再合并。
/// 此前首屏唯一数据源是服务端 `lastChatList`，接口一挂用户就完全看不到会话
/// （SDK 早有 `XZLLIMClient.getConversations()`，但客户端从未调用）。
///
/// v12 起昵称/头像落盘（走查反馈：冷启动裸 userId+占位头像、服务端回来
/// 整列表跳一遍）——首屏即完整形态，服务端只做静默校准。
Conversation? localRowToConversation(
  Map<String, dynamic> row, {
  required String currentUserId,
}) {
  final chatId = row['chatId']?.toString() ?? '';
  if (chatId.isEmpty) return null;

  final groupName = row['groupName']?.toString() ?? '';
  final targetUserName = row['targetUserName']?.toString() ?? '';
  final targetUserAvatar = row['targetUserAvatar']?.toString() ?? '';
  final rawLastMsgTime = row['lastMsgTime'];
  final lastMsgTime = rawLastMsgTime is num ? rawLastMsgTime.toInt() : null;

  return Conversation(
    // 群聊用群名兜底；单聊用落盘昵称（无则空，由 enrich 补）
    name: groupName.isNotEmpty ? groupName : targetUserName,
    headImage: targetUserAvatar,
    lastMessage: row['lastMessage']?.toString() ?? '',
    // 展示层（conversation_time）只认毫秒串，与 SDK 本地存储一致
    timestamp: lastMsgTime?.toString() ?? '',
    userId: currentUserId,
    unreadCount: (row['unreadCount'] as num?)?.toInt() ?? 0,
    chatId: chatId,
    chatType: (row['chatType'] as num?)?.toInt() ?? 1,
    targetUserId: row['targetUserId']?.toString(),
    // 落盘昵称/头像（v12）：进 targetUserName/targetUserAvatar 展示链
    targetUserName: targetUserName.isNotEmpty ? targetUserName : null,
    targetUserAvatar: targetUserAvatar.isNotEmpty ? targetUserAvatar : null,
    groupId: row['groupId']?.toString(),
    groupName: groupName,
    lastMsgId: row['lastMsgId']?.toString(),
    lastMsgTime: lastMsgTime,
    lastMsgFormat: (row['lastMsgFormat'] as num?)?.toInt(),
    atMeFlag: (row['atMe'] as num?)?.toInt() == 1,
  );
}
