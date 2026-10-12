/// 聊天页展示名解析（PP-149）。
///
/// 空态此前只读 `conversation.name`，而该字段在部分入口（搜索/收藏跳转等）
/// 被塞入 targetUserId 兜底值，导致空态中央显示裸 ID
/// （AppBar 因走 `targetUserInfo` 链路显示的是昵称，两处不一致）。
library;

import 'package:get/get.dart';

/// 解析聊天页空态的展示名；**裸 ID（name 恰为 targetUserId）不作展示名**。
String chatEmptyDisplayName({
  required String? userFullName,
  required String? userName,
  required String? targetUserName,
  required String name,
  required String? targetUserId,
}) {
  for (final candidate in <String?>[userFullName, userName, targetUserName]) {
    if (candidate != null && candidate.isNotEmpty) return candidate;
  }
  final bareId = targetUserId != null &&
      targetUserId.isNotEmpty &&
      name == targetUserId;
  if (!bareId && name.isNotEmpty) return name;
  return '未知用户'.tr;
}
