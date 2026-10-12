import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/message_id_updater.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

ChatMessage _buildMessage({
  required String clientMsgId,
  required String msgId,
  String content = 'hello',
}) {
  return ChatMessage(
    clientMsgId: clientMsgId,
    msgId: msgId,
    content: content,
    fromUserId: '1001',
    toUserId: '1002',
    type: 1,
    status: MessageStatus.sending,
    timestamp: DateTime(2026, 4, 20, 10, 0, 0),
    chatId: '100-1-1001-1002',
  );
}

void main() {
  group('MessageIdUpdater', () {
    test('findMessageIndex prefers clientMsgId before server msgId', () {
      final messages = <ChatMessage>[
        _buildMessage(clientMsgId: 'client-a', msgId: 'server-a'),
        _buildMessage(clientMsgId: 'server-a', msgId: 'server-b'),
      ];

      final index = MessageIdUpdater.findMessageIndex(messages, 'server-a');

      expect(index, 1);
    });

    test('updateServerMsgId updates message matched by clientMsgId only', () {
      final messages = <ChatMessage>[
        _buildMessage(clientMsgId: 'client-1', msgId: ''),
        _buildMessage(clientMsgId: 'client-2', msgId: 'server-2'),
      ];

      final updated = MessageIdUpdater.updateServerMsgId(messages, 'client-1', 'server-1');

      expect(updated, isNotNull);
      expect(updated!.clientMsgId, 'client-1');
      expect(updated.msgId, 'server-1');
      expect(messages.first.msgId, 'server-1');
      expect(messages[1].msgId, 'server-2');
    });

    test('hasServerMsgId returns false when server id is empty', () {
      final message = _buildMessage(clientMsgId: 'client-1', msgId: '');

      expect(MessageIdUpdater.hasServerMsgId(message), isFalse);
    });
  });
}
