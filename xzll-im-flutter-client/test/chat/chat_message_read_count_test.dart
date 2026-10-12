import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

/// feat-group-read-count：ChatMessage.readCount（群消息已读人数）。
void main() {
  group('ChatMessage.readCount', () {
    test('fromJson 解析 readCount', () {
      final msg = ChatMessage.fromJson({
        'clientMsgId': 'c1',
        'msgId': '100',
        'content': 'hi',
        'fromUserId': 'u1',
        'toUserId': 'g1',
        'type': 1,
        'timestamp': null,
        'chatId': '100-2-g1',
        'readCount': 3,
      });
      expect(msg.readCount, 3);
    });

    test('fromJson 无 readCount 时为 null', () {
      final msg = ChatMessage.fromJson({
        'clientMsgId': 'c1',
        'msgId': '100',
        'content': 'hi',
        'fromUserId': 'u1',
        'toUserId': 'u2',
        'type': 1,
        'timestamp': null,
        'chatId': '100-1-1-2',
      });
      expect(msg.readCount, isNull);
    });

    test('copyWith 保留 readCount', () {
      final msg = ChatMessage(
        clientMsgId: 'c1',
        msgId: '100',
        content: 'hi',
        fromUserId: 'u1',
        toUserId: 'g1',
        type: 1,
        timestamp: DateTime.now(),
        chatId: '100-2-g1',
        readCount: 3,
      );
      final updated = msg.copyWith(status: MessageStatus.readed);
      expect(updated.readCount, 3);
      expect(updated.status, MessageStatus.readed);
    });
  });
}
