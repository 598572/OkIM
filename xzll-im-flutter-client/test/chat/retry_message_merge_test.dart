import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/retry_message_merge.dart';

/// PP-082：重试成功后气泡类型丢失。
///
/// `imsdk_manager.retryMessage` 成功分支 new 的「壳」是 type=0/chatId=''/toUserId=''，
/// 调用方直接替换列表项 → 图片/语音/文件消息重试后退化成文本气泡（正文变原始 JSON）。
ChatMessage _msg({
  int? type,
  String chatId = 'c2c_100_200',
  String toUserId = '200',
  String content = '{"filePath":"/x/a.jpg"}',
  String clientMsgId = 'c1',
  String msgId = '',
}) => ChatMessage(
  clientMsgId: clientMsgId,
  msgId: msgId,
  content: content,
  fromUserId: '100',
  toUserId: toUserId,
  type: type ?? MessageType.image.code,
  status: MessageStatus.fail,
  timestamp: DateTime(2026, 9, 17, 10, 0),
  chatId: chatId,
);

/// SDK 回的「壳」：type=0、chatId/toUserId 空
ChatMessage _ack({
  String clientMsgId = 'c1',
  String msgId = 'srv-1',
  String content = '{"filePath":"/x/a.jpg"}',
  MessageStatus status = MessageStatus.sending,
}) => ChatMessage(
  clientMsgId: clientMsgId,
  msgId: msgId,
  content: content,
  fromUserId: '100',
  toUserId: '',
  type: 0,
  status: status,
  timestamp: DateTime(2026, 9, 17, 10, 1),
  chatId: '',
);

void main() {
  group('mergeRetriedMessage（PP-082）', () {
    test('图片消息重试后仍是图片（类型不丢）', () {
      final merged = mergeRetriedMessage(_msg(), _ack());
      expect(
        merged.type,
        MessageType.image.code,
        reason: 'PP-082：以原消息为底合并，type 必须保留',
      );
    });

    test('chatId / toUserId 不丢（原先被壳里的空串覆盖）', () {
      final merged = mergeRetriedMessage(_msg(), _ack());
      expect(merged.chatId, 'c2c_100_200');
      expect(merged.toUserId, '200');
    });

    test('服务端回的 msgId 覆盖原值', () {
      final merged = mergeRetriedMessage(_msg(), _ack(msgId: 'srv-9'));
      expect(merged.msgId, 'srv-9');
    });

    test('服务端没回 msgId 时保留原值（不写成空串）', () {
      final merged = mergeRetriedMessage(_msg(msgId: 'old'), _ack(msgId: ''));
      expect(merged.msgId, 'old');
    });

    test('服务端回了新正文 → 覆盖', () {
      final merged = mergeRetriedMessage(
        _msg(content: '旧'),
        _ack(content: '服务端规范化后的正文'),
      );
      expect(merged.content, '服务端规范化后的正文');
    });

    test('服务端没回正文（空）→ 保留原正文，不被清空', () {
      final merged = mergeRetriedMessage(
        _msg(content: '原文'),
        _ack(content: ''),
      );
      expect(merged.content, '原文');
    });

    test('状态沿用回执（原先被 original 的 sending 覆盖，会把重试成功判成仍在发）', () {
      final merged = mergeRetriedMessage(
        _msg(),
        _ack(status: MessageStatus.serverReceived),
      );
      expect(merged.status, MessageStatus.serverReceived);
    });

    test('时间戳可覆盖为本次重试时间', () {
      final t = DateTime(2026, 9, 17, 12, 0);
      final merged = mergeRetriedMessage(_msg(), _ack(), timestamp: t);
      expect(merged.timestamp, t);
    });
  });
}
