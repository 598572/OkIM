import 'package:xzll_im_flutter_client/models/domain/conversation.dart';

/// 会话列表合并时保留本地的置顶/免打扰设置。
///
/// 背景：服务端 lastChatList 会返回 pinned/muted（权威字段），但 SDK 同步接口
/// 可能偶发失败或用户刚切换后立即下拉刷新，此时服务端还是旧值。以 OR 合并
/// 保证“本机刚设置的置顶/免打扰”在刷新后不丢（对齐微信：本机偏好优先）。
/// 边界：跨设备取消置顶/免打扰需等同步成功后在另一端生效；如后续引入
/// settings.updatedAt 可升级为时间戳合并。
Conversation mergeConversationWithLocalSettings({
  required Conversation server,
  required Conversation local,
}) {
  return server.copyWith(
    isPinned: server.isPinned || local.isPinned,
    isMuted: server.isMuted || local.isMuted,
  );
}

/// 本地消息比服务端新时的会话合并（PP-146）。
///
/// 语义：本地 lastMsgTime 更大 ⇒ 用户刚在本机发过消息，消息体/时间/未读取本地。
/// 但**身份字段必须保住服务端的**——服务端 `lastChatList` 是 `targetUserId` 的唯一来源
/// （`ImChatServiceImpl` 只 set otherUserId / groupName；客户端拿这个 id 批量补昵称头像）。
///
/// 原实现直接返回 `local`，把服务端的 targetUserId 一并冲掉：补全函数
/// `enrichConversationsWithUserInfo` 因 userIds 为空而整体跳过，
/// 表现为「单聊名字头像空白、群聊与通讯录正常」。
Conversation mergeLocalNewerConversation({
  required Conversation server,
  required Conversation local,
}) {
  return server.copyWith(
    isPinned: server.isPinned || local.isPinned,
    isMuted: server.isMuted || local.isMuted,
    // 本地刚发送的消息体与时间
    lastMessage: local.lastMessage,
    lastMsgId: local.lastMsgId,
    lastMsgTime: local.lastMsgTime,
    lastMsgFormat: local.lastMsgFormat,
    unreadCount: local.unreadCount,
    // 身份字段：服务端优先，服务端为空才回落到本地
    targetUserId: _preferNonEmpty(server.targetUserId, local.targetUserId),
    targetUserName: _preferNonEmpty(server.targetUserName, local.targetUserName),
    targetUserAvatar: _preferNonEmpty(
      server.targetUserAvatar,
      local.targetUserAvatar,
    ),
    groupName: _preferNonEmpty(server.groupName, local.groupName),
    groupAvatar: _preferNonEmpty(server.groupAvatar, local.groupAvatar),
  );
}

/// 取第一个非空值；两者都空时返回 primary（保持与 server 一致，不引入空串覆盖）。
String? _preferNonEmpty(String? primary, String? fallback) {
  if (primary != null && primary.isNotEmpty) return primary;
  if (fallback != null && fallback.isNotEmpty) return fallback;
  return primary;
}
