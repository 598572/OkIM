import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

/// 消息合并去重算法（纯函数，零 GetX/IO 依赖）。
///
/// fix-client-ui-quality：从 chat_logic 抽出，便于单测钉住"丢消息/重复/状态
/// 错乱"等 IM 最易出的 bug（此前零覆盖）。行为与原 _mergeMessagesIntoCurrentList
/// 内联实现一致，仅迁移为可独立测试的纯函数。
class MessageMerger {
  MessageMerger._();

  /// 消息合并去重 key：服务端 msgId 优先 > 本地 clientMsgId > 临时五字段兜底。
  static String mergeKey(ChatMessage message) {
    if (message.msgId.isNotEmpty) return 's:${message.msgId}';
    if (message.clientMsgId.isNotEmpty) return 'c:${message.clientMsgId}';
    return 'tmp:${message.chatId}:${message.fromUserId}:${message.toUserId}:'
        '${message.timestamp.millisecondsSinceEpoch}:${message.content.hashCode}';
  }

  /// 状态合并决策：新状态是否应覆盖旧状态（客户端/服务端统一只升不降语义）。
  /// - 已读(4)/撤回(5) 是终态：只允许更高 code 覆盖（撤回可覆盖已读），
  ///   不允许迟到/重复 ACK 或历史行把已读降回未读（fix-c2c-read-flaky）；
  /// - 未达终态：正常升级（0→1→3→4）；发送失败(-1) 视为显式失败态，
  ///   可覆盖发送中(0)/送达(1)/未读(3)（否则 DB 落库的 fail 会被内存 sending 掩盖成转圈）。
  static bool shouldApplyNewStatus(
    MessageStatus oldStatus,
    MessageStatus newStatus,
  ) {
    if (oldStatus.code >= MessageStatus.readed.code) {
      return newStatus.code > oldStatus.code;
    }
    return newStatus.code > oldStatus.code || newStatus == MessageStatus.fail;
  }

  /// 合并两条同 key 消息：新消息字段优先，为空则保留旧值。
  /// status/withdrawStatus 只升不降（修复前 `status: newMessage.status` 无条件覆盖，
  /// 重进会话拉到服务端历史会把本地已读(4) 降回未读(3) →「再重进又变未读」）。
  static ChatMessage mergeMessage(
    ChatMessage oldMessage,
    ChatMessage newMessage,
  ) {
    return oldMessage.copyWith(
      clientMsgId: newMessage.clientMsgId.isNotEmpty
          ? newMessage.clientMsgId
          : oldMessage.clientMsgId,
      msgId: newMessage.msgId.isNotEmpty ? newMessage.msgId : oldMessage.msgId,
      content: newMessage.content.isNotEmpty
          ? newMessage.content
          : oldMessage.content,
      status: shouldApplyNewStatus(oldMessage.status, newMessage.status)
          ? newMessage.status
          : oldMessage.status,
      withdrawStatus:
          newMessage.withdrawStatus.code > oldMessage.withdrawStatus.code
          ? newMessage.withdrawStatus
          : oldMessage.withdrawStatus,
      // 群已读人数：不持久化，本地恒为 null，必须用服务端历史的 readCount 覆盖。
      readCount: newMessage.readCount ?? oldMessage.readCount,
      // 发送者昵称/头像：服务端历史/推送携带，本地 DB 可能为空，需合并保留
      fromNickname: newMessage.fromNickname?.isNotEmpty == true
          ? newMessage.fromNickname
          : oldMessage.fromNickname,
      fromAvatar: newMessage.fromAvatar?.isNotEmpty == true
          ? newMessage.fromAvatar
          : oldMessage.fromAvatar,
    );
  }

  /// 把 [incoming] 合并进 [current]，返回按时间升序（同时间按 mergeKey 稳定排序）
  /// 的新列表。`replace=true` 时 [current] 不参与合并（用于整批替换场景）。
  static List<ChatMessage> mergeIntoList(
    List<ChatMessage> current,
    List<ChatMessage> incoming, {
    bool replace = false,
  }) {
    final merged = <String, ChatMessage>{};

    if (!replace) {
      for (final message in current) {
        merged[mergeKey(message)] = message;
      }
    }

    for (final message in incoming) {
      final key = mergeKey(message);
      final existing = merged[key];
      if (existing != null) {
        merged[key] = mergeMessage(existing, message);
        continue;
      }
      // 服务端历史行（msgId 有值、clientMsgId 常为空）关联本地 pending 行
      // （msgId 空、clientMsgId 有值）：与 DB 层 _findExistingMessageRow 的
      // 兜底规则保持一致，避免「同一条消息渲染成两行（对勾 + 0 已读）」。
      if (message.msgId.isNotEmpty) {
        final pending = _findPendingMatch(merged, message);
        if (pending != null) {
          final mergedMessage = mergeMessage(pending, message);
          merged.remove(mergeKey(pending));
          merged[mergeKey(mergedMessage)] = mergedMessage;
          continue;
        }
      }
      merged[key] = message;
    }

    final sorted = merged.values.toList()
      ..sort((a, b) {
        final timeCompare = a.timestamp.compareTo(b.timestamp);
        if (timeCompare != 0) return timeCompare;
        return mergeKey(a).compareTo(mergeKey(b));
      });

    return sorted;
  }

  /// 在已合并集合里找与 [incoming] 同一条消息的本地 pending 行。
  ///
  /// 只匹配 msgId 为空的行（发送中/刚发送未回填 msgId），关联优先级：
  /// 1. clientMsgId 精确一致（最可靠）；
  /// 2. chatId+fromUserId+type+content 精确一致（仅命中 1 行时）；
  /// 3. 上述 content 落空时 timestamp±2s 兜底（仅命中 1 行时）。
  /// 多命中一律拒绝关联，避免交叉错位（与 DB 层语义一致）。
  static ChatMessage? _findPendingMatch(
    Map<String, ChatMessage> entries,
    ChatMessage incoming,
  ) {
    final pendingCandidates = entries.values
        .where(
          (m) =>
              m.msgId.isEmpty &&
              m.chatId == incoming.chatId &&
              m.fromUserId == incoming.fromUserId &&
              m.type == incoming.type,
        )
        .toList();
    if (pendingCandidates.isEmpty) return null;

    if (incoming.clientMsgId.isNotEmpty) {
      final byClientMsgId = pendingCandidates
          .where((m) => m.clientMsgId == incoming.clientMsgId)
          .toList();
      if (byClientMsgId.length == 1) return byClientMsgId.first;
    }

    final byContent = pendingCandidates
        .where((m) => m.content == incoming.content)
        .toList();
    if (byContent.isNotEmpty) {
      // 同 content 多条（如连续发多条相同内容消息）：按 pending 插入顺序 FIFO 关联。
      // 群消息回显按发送顺序到达，FIFO 保证逐条回填 msgId；若拒绝关联会导致这些消息
      // msgId 永空，已读增量刷新按 msgId 匹配永远找不到（feat-group-read-count-refresh）。
      return byContent.first;
    }

    final ts = incoming.timestamp.millisecondsSinceEpoch;
    final byTime = pendingCandidates
        .where((m) => (m.timestamp.millisecondsSinceEpoch - ts).abs() <= 2000)
        .toList();
    if (byTime.length == 1) return byTime.first;
    return null;
  }
}
