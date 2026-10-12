import 'package:xzll_im_flutter_client/models/domain/ai_answer_card.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/enum/message_type.dart';

/// 会话摘要分段样式（照稿 conv .prev：草稿红 / 发送者灰 / 类型灰 / 正文灰）。
enum ConversationSegmentStyle { plain, draft, sender, typeTag, atMe }

/// 会话摘要分段（纯数据，无 IO）。
class ConversationSegment {
  const ConversationSegment(this.text, this.style);

  final String text;
  final ConversationSegmentStyle style;
}

/// 生成会话列表摘要分段（纯函数，供视图 Text.rich 着色 + 单测覆盖）。
///
/// 稿（docs/design/ch07-okim-prototype.html convPrevHTML）：
/// - 草稿：「草稿：」前缀 danger 红，后接草稿正文；
/// - 群聊：发送者前缀（如「林哥：」）text-2；
/// - 消息类型前缀（[图片]/[语音]/[位置]/[文件]/…）text-3；
/// - 正文 text-2，20 字截断（草稿 15 字截断）。
List<ConversationSegment> buildConversationSegments(Conversation c) {
  final segments = <ConversationSegment>[];

  final draft = c.draft;
  if (draft != null && draft.isNotEmpty) {
    segments.add(
      const ConversationSegment('草稿：', ConversationSegmentStyle.draft),
    );
    final text = draft.length > 15 ? '${draft.substring(0, 15)}...' : draft;
    segments.add(ConversationSegment(text, ConversationSegmentStyle.plain));
    return segments;
  }

  final last = c.lastMessage;
  // 注意：群聊图片/语音等消息 lastMessage 常为空但 lastMsgFormat 非空（如「[图片]」），
  // 此时不能提前返回，应走下方 fmt 分支生成类型段。
  if ((last == null || last.isEmpty) && c.lastMsgFormat == null) return segments;

  // CH7W-069：[有人@我] 红色前缀（微信基准；草稿优先——有草稿时上面已 return）
  if (c.atMeFlag) {
    segments.add(
      const ConversationSegment('[有人@我]', ConversationSegmentStyle.atMe),
    );
  }

  // 群聊显示发送者名称前缀
  if (c.chatType == 2) {
    final sender = c.lastMessageSenderName;
    // CH7W-009：纯数字 ID（push 兜底产物）不显示为前缀，避免裸 userId 泄漏
    if (sender != null && sender.isNotEmpty && !_isNumericId(sender)) {
      segments.add(
        ConversationSegment('$sender: ', ConversationSegmentStyle.sender),
      );
    }
  }

  final safeLast = last ?? '';
  // M2：AI 回答卡（msgFormat=21）content 是自描述 JSON——预览显示正文而非
  // JSON 原文（上游 lastMsgFormat 缺失为 null 时也能兜住）
  final card = AiAnswerCard.tryParse(safeLast);
  if (card != null) {
    final text =
        card.text.length > 20 ? '${card.text.substring(0, 20)}...' : card.text;
    segments.add(
      const ConversationSegment('[AI助手] ', ConversationSegmentStyle.typeTag),
    );
    segments.add(ConversationSegment(text, ConversationSegmentStyle.plain));
    return segments;
  }
  final fmt = c.lastMsgFormat;
  if (fmt != null) {
    final summary = MessageType.getSummary(fmt, content: safeLast);
    // NP-06：lastMsgFormat=0（上游未带格式）时 getSummary 落到 unknown 的
    // 「[消息]」——预览无信息量。正文有文本就按文本展示；
    // 正文也空才保留「[消息]」兜底。
    if (summary == '[消息]' && safeLast.isNotEmpty) {
      final text = safeLast.length > 20 ? '${safeLast.substring(0, 20)}...' : safeLast;
      segments.add(ConversationSegment(text, ConversationSegmentStyle.plain));
      return segments;
    }
    if (fmt == MessageType.text.code) {
      final text = summary.length > 20 ? '${summary.substring(0, 20)}...' : summary;
      segments.add(ConversationSegment(text, ConversationSegmentStyle.plain));
    } else {
      segments.add(ConversationSegment(summary, ConversationSegmentStyle.typeTag));
    }
    return segments;
  }

  final text = safeLast.length > 20 ? '${safeLast.substring(0, 20)}...' : safeLast;
  segments.add(ConversationSegment(text, ConversationSegmentStyle.plain));
  return segments;
}

/// 纯数字（userId 形态）不当作昵称前缀展示。
bool _isNumericId(String s) => RegExp(r'^\d+$').hasMatch(s);

/// 群会话兜底名（CH7W-043）：群名优先 → 会话名 → 「群聊(群ID尾号4位)」
/// → 无 groupId 用 chatId 尾号 → 全无「群聊」。单聊直接返回展示名。
/// 弱网补全失败时至少能区分多个群。
String fallbackGroupName(Conversation c) {
  if (c.chatType != 2) {
    return c.name.isNotEmpty ? c.name : '未知用户';
  }
  final groupName = c.groupName?.trim() ?? '';
  if (groupName.isNotEmpty) return groupName;
  final name = c.name.trim();
  if (name.isNotEmpty) return name;
  final id = (c.groupId?.trim().isNotEmpty ?? false)
      ? c.groupId!.trim()
      : (c.chatId?.trim().isNotEmpty ?? false)
          ? c.chatId!.trim()
          : '';
  if (id.isEmpty) return '群聊';
  final tail = id.length > 4 ? id.substring(id.length - 4) : id;
  return '群聊($tail)';
}
