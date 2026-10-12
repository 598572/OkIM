import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_summary.dart';

/// CH7W-009：群聊会话摘要发送者前缀不展示裸 userId。
/// 纯数字 ID（push 兜底产物）不显示前缀，有昵称才显示。
Conversation _groupConv({String? senderName}) => Conversation(
      name: '',
      headImage: '',
      lastMessage: 'hi',
      timestamp: '',
      userId: '1001',
      unreadCount: 0,
      chatId: '100-2-9001',
      chatType: 2,
      groupId: '9001',
      lastMessageSenderName: senderName,
    );

void main() {
  test('纯数字发送者 ID 不显示前缀', () {
    final segments = buildConversationSegments(
      _groupConv(senderName: '12345678'),
    );
    final texts = segments.map((s) => s.text).join();
    expect(texts.contains('12345678'), isFalse);
    expect(texts, 'hi');
  });

  test('有昵称时显示「昵称: 」前缀', () {
    final segments = buildConversationSegments(
      _groupConv(senderName: '林哥'),
    );
    final texts = segments.map((s) => s.text).join();
    expect(texts, '林哥: hi');
  });

  test('senderName 为 null 不显示前缀', () {
    final segments = buildConversationSegments(_groupConv());
    expect(segments.map((s) => s.text).join(), 'hi');
  });

  test('「我」前缀保留显示', () {
    final segments = buildConversationSegments(
      _groupConv(senderName: '我'),
    );
    expect(segments.map((s) => s.text).join(), '我: hi');
  });

  test('M2：AI 回答卡 JSON 预览显示正文而非 JSON 原文', () {
    final conv = Conversation(
      name: '',
      headImage: '',
      lastMessage:
          '{"text":"团建集合时间是周六早上八点整","citations":[],"fallback":"全文"}',
      timestamp: '',
      userId: '1001',
      unreadCount: 0,
      chatId: '100-2-9001',
      chatType: 2,
      groupId: '9001',
      // lastMsgFormat 缺失（null）：上游事件未带格式时也要兜住
    );
    final segments = buildConversationSegments(conv);
    final texts = segments.map((s) => s.text).join();
    expect(texts.startsWith('[AI助手] '), isTrue, reason: '类型前缀标识 AI 回答');
    expect(texts.contains('团建集合时间是周六早上八点整'), isTrue, reason: '预览显示正文');
    expect(texts.contains('citations'), isFalse, reason: 'JSON 原文不得透出');
  });
}
