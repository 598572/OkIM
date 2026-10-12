import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

ChatMessage _build({
  String clientMsgId = 'client-1',
  String msgId = 'server-1',
  String content = 'hello',
  String fromUserId = 'u1',
  String toUserId = 'u2',
  int type = 1,
  MessageStatus status = MessageStatus.sending,
  DateTime? timestamp,
  MessageWithdrawStatus withdrawStatus = MessageWithdrawStatus.no,
  String chatId = 'chat-1',
  String? replyToMsgId,
  String? replyToContent,
  String? replyToUser,
}) {
  return ChatMessage(
    clientMsgId: clientMsgId,
    msgId: msgId,
    content: content,
    fromUserId: fromUserId,
    toUserId: toUserId,
    type: type,
    status: status,
    timestamp: timestamp ?? DateTime(2026, 1, 1, 10, 0, 0),
    withdrawStatus: withdrawStatus,
    chatId: chatId,
    replyToMsgId: replyToMsgId,
    replyToContent: replyToContent,
    replyToUser: replyToUser,
  );
}

void main() {
  group('ChatMessage.copyWith', () {
    test('returns a new instance and does not mutate the original', () {
      final original = _build();
      final copied = original.copyWith(status: MessageStatus.readed);

      expect(identical(original, copied), isFalse);
      expect(original.status, MessageStatus.sending);
      expect(copied.status, MessageStatus.readed);
    });

    test('overrides only the specified field and keeps the rest', () {
      final original = _build();
      final copied = original.copyWith(msgId: 'server-2');

      expect(copied.msgId, 'server-2');
      expect(copied.clientMsgId, original.clientMsgId);
      expect(copied.content, original.content);
      expect(copied.fromUserId, original.fromUserId);
      expect(copied.toUserId, original.toUserId);
      expect(copied.type, original.type);
      expect(copied.status, original.status);
      expect(copied.timestamp, original.timestamp);
      expect(copied.withdrawStatus, original.withdrawStatus);
      expect(copied.chatId, original.chatId);
      expect(copied.replyToMsgId, original.replyToMsgId);
    });

    test('overrides multiple fields at once', () {
      final original = _build();
      final copied = original.copyWith(
        content: 'hi',
        status: MessageStatus.serverReceived,
        withdrawStatus: MessageWithdrawStatus.yes,
      );

      expect(copied.content, 'hi');
      expect(copied.status, MessageStatus.serverReceived);
      expect(copied.withdrawStatus, MessageWithdrawStatus.yes);
      expect(copied.clientMsgId, original.clientMsgId);
      expect(copied.chatId, original.chatId);
    });

    test('preserves nullable reply fields when copying an unrelated field', () {
      final original = _build(
        replyToMsgId: 'msg-orig',
        replyToContent: 'orig content',
        replyToUser: 'Alice',
      );
      final copied = original.copyWith(status: MessageStatus.readed);

      expect(copied.replyToMsgId, 'msg-orig');
      expect(copied.replyToContent, 'orig content');
      expect(copied.replyToUser, 'Alice');
    });

    test('called with no args preserves every field (reply fields stay null)', () {
      final original = _build(); // reply fields null
      final copied = original.copyWith();

      expect(copied.clientMsgId, original.clientMsgId);
      expect(copied.msgId, original.msgId);
      expect(copied.status, original.status);
      expect(copied.replyToMsgId, isNull);
      expect(copied.replyToContent, isNull);
      expect(copied.replyToUser, isNull);
    });
  });

  group('ChatMessage.fromJson', () {
    test('parses all fields from a complete json map', () {
      final json = <String, dynamic>{
        'clientMsgId': 'c-1',
        'msgId': 's-1',
        'content': 'hi',
        'fromUserId': 'u1',
        'toUserId': 'u2',
        'type': 2,
        'status': 4, // readed
        'timestamp': '2026-03-01T09:00:00.000',
        'withdrawStatus': 1, // yes
        'chatId': 'chat-1',
        'replyToMsgId': 'r-1',
        'replyToContent': 'rc',
        'replyToUser': 'Bob',
      };

      final m = ChatMessage.fromJson(json);

      expect(m.clientMsgId, 'c-1');
      expect(m.msgId, 's-1');
      expect(m.content, 'hi');
      expect(m.fromUserId, 'u1');
      expect(m.toUserId, 'u2');
      expect(m.type, 2);
      expect(m.status, MessageStatus.readed);
      expect(m.timestamp, DateTime(2026, 3, 1, 9, 0, 0));
      expect(m.withdrawStatus, MessageWithdrawStatus.yes);
      expect(m.chatId, 'chat-1');
      expect(m.replyToMsgId, 'r-1');
      expect(m.replyToContent, 'rc');
      expect(m.replyToUser, 'Bob');
    });

    test('applies defaults for status, withdrawStatus, timestamp when missing', () {
      final json = <String, dynamic>{
        'clientMsgId': 'c-1',
        'msgId': 's-1',
        'content': 'hi',
        'fromUserId': 'u1',
        'toUserId': 'u2',
        'type': 1,
        'chatId': 'chat-1',
        // status, withdrawStatus, timestamp deliberately absent
      };

      final m = ChatMessage.fromJson(json);

      expect(m.status, MessageStatus.sending);
      expect(m.withdrawStatus, MessageWithdrawStatus.no);
      // timestamp default is DateTime.timestamp() (current time): assert non-null only.
      expect(m.timestamp, isNotNull);
    });

    test('decodes status enum by integer code', () {
      final base = <String, dynamic>{
        'clientMsgId': 'c',
        'msgId': 's',
        'content': 'x',
        'fromUserId': 'a',
        'toUserId': 'b',
        'type': 1,
        'chatId': 'c',
      };

      expect(
        ChatMessage.fromJson({...base, 'status': -1}).status,
        MessageStatus.fail,
      );
      expect(
        ChatMessage.fromJson({...base, 'status': 5}).status,
        MessageStatus.withdraw,
      );
    });

    test('throws TypeError when a required String field (clientMsgId) is missing', () {
      final json = <String, dynamic>{
        'msgId': 's',
        'content': 'x',
        'fromUserId': 'a',
        'toUserId': 'b',
        'type': 1,
        'chatId': 'c',
      };

      expect(() => ChatMessage.fromJson(json), throwsA(isA<TypeError>()));
    });

    test('throws TypeError when required numeric field (type) is missing', () {
      final json = <String, dynamic>{
        'clientMsgId': 'c',
        'msgId': 's',
        'content': 'x',
        'fromUserId': 'a',
        'toUserId': 'b',
        'chatId': 'c',
      };

      expect(() => ChatMessage.fromJson(json), throwsA(isA<TypeError>()));
    });

    test('throws TypeError when type is a non-numeric string', () {
      final json = <String, dynamic>{
        'clientMsgId': 'c',
        'msgId': 's',
        'content': 'x',
        'fromUserId': 'a',
        'toUserId': 'b',
        'type': 'not-a-number',
        'chatId': 'c',
      };

      expect(() => ChatMessage.fromJson(json), throwsA(isA<TypeError>()));
    });
  });

  group('ChatMessage.toJson', () {
    test('serializes enums to integer codes and timestamp to an ISO string', () {
      final m = _build(
        status: MessageStatus.readed,
        withdrawStatus: MessageWithdrawStatus.yes,
        timestamp: DateTime(2026, 5, 1, 12, 30, 45),
      );

      final json = m.toJson();

      expect(json['status'], 4);
      expect(json['withdrawStatus'], 1);
      expect(json['type'], 1);
      expect(json['timestamp'], isA<String>());
      expect(
        DateTime.parse(json['timestamp'] as String),
        DateTime(2026, 5, 1, 12, 30, 45),
      );
    });

    test('includes nullable reply fields as null when unset', () {
      final m = _build(); // reply fields null

      final json = m.toJson();

      expect(json.containsKey('replyToMsgId'), isTrue);
      expect(json['replyToMsgId'], isNull);
      expect(json['replyToContent'], isNull);
      expect(json['replyToUser'], isNull);
    });

    test('round-trips through toJson then fromJson preserving every field', () {
      final original = _build(
        status: MessageStatus.serverReceived,
        withdrawStatus: MessageWithdrawStatus.yes,
        replyToMsgId: 'r-1',
        replyToContent: 'rc',
        replyToUser: 'Bob',
      );

      final roundTripped = ChatMessage.fromJson(original.toJson());

      expect(roundTripped.clientMsgId, original.clientMsgId);
      expect(roundTripped.msgId, original.msgId);
      expect(roundTripped.content, original.content);
      expect(roundTripped.fromUserId, original.fromUserId);
      expect(roundTripped.toUserId, original.toUserId);
      expect(roundTripped.type, original.type);
      expect(roundTripped.status, original.status);
      expect(roundTripped.timestamp, original.timestamp);
      expect(roundTripped.withdrawStatus, original.withdrawStatus);
      expect(roundTripped.chatId, original.chatId);
      expect(roundTripped.replyToMsgId, original.replyToMsgId);
      expect(roundTripped.replyToContent, original.replyToContent);
      expect(roundTripped.replyToUser, original.replyToUser);
    });
  });
}
