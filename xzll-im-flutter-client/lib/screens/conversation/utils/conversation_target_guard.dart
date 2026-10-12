import 'package:xzll_im_flutter_client/models/domain/conversation.dart';

/// 会话是否具备可打开的目标（单聊有对端 userId / 群聊有 groupId）。
///
/// 真机实锤（走查7轮）：收藏跳转 → 历史增量同步回的消息 fromUserId 为空时，
/// 会构造出 targetUserId/groupId 均空的「幽灵会话」被加进列表——显示
/// 「未知用户」、点开被 openChat 校验拦下报「缺少目标信息」。
/// 加进列表前用本函数拦截（与 openChat 校验同一判据）。
bool hasOpenableTarget(Conversation conversation) {
  final target = conversation.targetUserId;
  if (target != null && target.isNotEmpty) return true;
  final group = conversation.groupId;
  return group != null && group.isNotEmpty;
}
