import 'package:xzll_im_flutter_client/models/domain/conversation.dart';

/// 会话列表静默合并（走查反馈：冷启动服务端数据回来后整列表两次 assignAll，
/// 头像/昵称/顺序肉眼可见跳一遍——微信式体验要求「拉到新数据后只动变化的行」）。
///
/// 语义：
/// - 以 chatId 为键；incoming 中与 current 内容相同的行**保持同一实例**
///   （ListView 同 widget 直接跳过重绘，头像不闪）；
/// - 内容变化的行用 incoming 的新实例原位替换；
/// - incoming 新增的行追加到尾部（排序由调用方统一做一次）；
/// - current 有而 incoming 没有的行**保留**（分页语义：本页不含≠已删除）。
List<Conversation> diffMergeConversations(
  List<Conversation> current,
  List<Conversation> incoming,
) {
  final incomingByChatId = <String, Conversation>{
    for (final c in incoming)
      if (c.chatId != null && c.chatId!.isNotEmpty) c.chatId!: c,
  };
  final keptIds = <String>{};

  final merged = <Conversation>[];
  for (final cur in current) {
    final id = cur.chatId;
    final next = (id == null) ? null : incomingByChatId[id];
    if (next == null) {
      merged.add(cur); // 分页外/已删除判定不在本步做，保留现值
    } else {
      keptIds.add(id!);
      // 裸 ID 名保护：incoming 昵称是占位（批量昵称接口偶发失败）而本地
      // 落盘有真名/头像时，继承本地的展示信息，不让真名被裸 ID 打回
      var candidate = next;
      if (isBareConversationName(next) && !isBareConversationName(cur)) {
        candidate = next.copyWith(
          targetUserName: cur.targetUserName,
          targetUserAvatar: cur.targetUserAvatar,
        );
      }
      merged.add(conversationDisplayEquals(cur, candidate) ? cur : candidate);
    }
  }
  for (final n in incoming) {
    final id = n.chatId;
    if (id == null || id.isEmpty) continue;
    if (!keptIds.contains(id) && !merged.any((c) => c.chatId == id)) {
      merged.add(n);
    }
  }
  return merged;
}

/// 裸 ID 占位名判定：昵称为空，或昵称==targetUserId（服务端
/// _parseConversationFromJson 用「暂时用ID」占位，真实昵称由 enrich 补）。
bool isBareConversationName(Conversation c) {
  final name = c.targetUserName;
  if (name == null || name.isEmpty) return true;
  final tid = c.targetUserId;
  return tid != null && tid.isNotEmpty && name == tid;
}

/// 时间单位归一：本地会话表（SDK）写秒，服务端/消息路径写毫秒。
/// 2000-2100 年的秒值恒 < 1e11，毫秒值恒 > 1e11。
int? normalizedLastMsgMillis(int? t) {
  if (t == null) return null;
  return t < 100000000000 ? t * 1000 : t;
}

/// 渲染相关字段是否一致（一致则复用旧实例，避免行重绘闪烁）。
bool conversationDisplayEquals(Conversation a, Conversation b) {
  return a.chatId == b.chatId &&
      a.unreadCount == b.unreadCount &&
      a.lastMessage == b.lastMessage &&
      a.timestamp == b.timestamp &&
      a.lastMsgFormat == b.lastMsgFormat &&
      a.lastMsgId == b.lastMsgId &&
      a.lastMsgTime == b.lastMsgTime &&
      a.targetUserName == b.targetUserName &&
      a.targetUserAvatar == b.targetUserAvatar &&
      a.groupName == b.groupName &&
      a.groupAvatar == b.groupAvatar &&
      a.headImage == b.headImage &&
      a.name == b.name &&
      a.isPinned == b.isPinned &&
      a.isMuted == b.isMuted &&
      a.atMeFlag == b.atMeFlag &&
      a.memberCount == b.memberCount;
}
