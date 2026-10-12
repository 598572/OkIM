import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';

Conversation _build({
  String name = 'Alice',
  String headImage = 'img',
  String? lastMessage,
  String timestamp = '2026-01-01',
  String userId = 'u1',
  int unreadCount = 0,
  String? targetUserId,
  String? targetUserName,
  String? targetUserAvatar,
  int? lastMsgFormat,
  String? lastMsgId,
  int? lastMsgTime,
  String? chatId,
  int? chatType,
  String? groupId,
  String? groupName,
  String? groupAvatar,
  int? memberCount,
  String? lastMessageSenderName,
  String? draft,
  bool isPinned = false,
  bool isMuted = false,
}) {
  return Conversation(
    name: name,
    headImage: headImage,
    lastMessage: lastMessage,
    timestamp: timestamp,
    userId: userId,
    unreadCount: unreadCount,
    targetUserId: targetUserId,
    targetUserName: targetUserName,
    targetUserAvatar: targetUserAvatar,
    lastMsgFormat: lastMsgFormat,
    lastMsgId: lastMsgId,
    lastMsgTime: lastMsgTime,
    chatId: chatId,
    chatType: chatType,
    groupId: groupId,
    groupName: groupName,
    groupAvatar: groupAvatar,
    memberCount: memberCount,
    lastMessageSenderName: lastMessageSenderName,
    draft: draft,
    isPinned: isPinned,
    isMuted: isMuted,
  );
}

Map<String, dynamic> _minimalJson() => <String, dynamic>{
      'name': 'Alice',
      'headImage': 'img',
      'timestamp': '2026-01-01',
      'userId': 'u1',
    };

void main() {
  group('Conversation.copyWith', () {
    test('returns a new instance and does not mutate the original', () {
      final original = _build(unreadCount: 3);
      final copied = original.copyWith(unreadCount: 0);

      expect(identical(original, copied), isFalse);
      expect(original.unreadCount, 3);
      expect(copied.unreadCount, 0);
    });

    test('overrides only the specified field and keeps the rest', () {
      final original = _build(unreadCount: 5, draft: 'hello', isPinned: true);
      final copied = original.copyWith(unreadCount: 1);

      expect(copied.unreadCount, 1);
      expect(copied.draft, 'hello');
      expect(copied.isPinned, isTrue);
      expect(copied.name, original.name);
      expect(copied.timestamp, original.timestamp);
      expect(copied.userId, original.userId);
    });

    test('overrides group-specific fields', () {
      final original = _build(chatType: 1);
      final copied = original.copyWith(
        chatType: 2,
        groupId: 'g-1',
        groupName: 'Family',
        memberCount: 10,
        lastMessageSenderName: 'Bob',
      );

      expect(copied.chatType, 2);
      expect(copied.groupId, 'g-1');
      expect(copied.groupName, 'Family');
      expect(copied.memberCount, 10);
      expect(copied.lastMessageSenderName, 'Bob');
      // unrelated non-group fields preserved
      expect(copied.name, original.name);
      expect(copied.userId, original.userId);
    });

    test('called with no args preserves every field', () {
      final original = _build(
        groupId: 'g-1',
        isMuted: true,
        draft: 'draft text',
        targetUserId: 't-1',
      );
      final copied = original.copyWith();

      expect(copied.groupId, 'g-1');
      expect(copied.isMuted, isTrue);
      expect(copied.draft, 'draft text');
      expect(copied.targetUserId, 't-1');
    });
  });

  group('Conversation.fromJson', () {
    test('parses all fields from a complete json map', () {
      final json = <String, dynamic>{
        'name': 'Alice',
        'headImage': 'img',
        'lastMessage': 'hi',
        'timestamp': '2026-01-01',
        'userId': 'u1',
        'unreadCount': 7,
        'chatType': 2,
        'groupId': 'g-1',
        'memberCount': 5,
        'draft': 'draft',
        'isPinned': true,
        'isMuted': true,
      };

      final c = Conversation.fromJson(json);

      expect(c.name, 'Alice');
      expect(c.headImage, 'img');
      expect(c.lastMessage, 'hi');
      expect(c.timestamp, '2026-01-01');
      expect(c.userId, 'u1');
      expect(c.unreadCount, 7);
      expect(c.chatType, 2);
      expect(c.groupId, 'g-1');
      expect(c.memberCount, 5);
      expect(c.draft, 'draft');
      expect(c.isPinned, isTrue);
      expect(c.isMuted, isTrue);
    });

    test('unreadCount defaults to 0 when missing', () {
      expect(Conversation.fromJson(_minimalJson()).unreadCount, 0);
    });

    test('draft defaults to empty string when missing', () {
      expect(Conversation.fromJson(_minimalJson()).draft, '');
    });

    test('isPinned and isMuted default to false when missing', () {
      final c = Conversation.fromJson(_minimalJson());
      expect(c.isPinned, isFalse);
      expect(c.isMuted, isFalse);
    });

    test('optional fields are null when keys are absent', () {
      final c = Conversation.fromJson(_minimalJson());
      expect(c.lastMessage, isNull);
      expect(c.targetUserId, isNull);
      expect(c.chatType, isNull);
      expect(c.groupId, isNull);
      expect(c.memberCount, isNull);
      expect(c.lastMessageSenderName, isNull);
    });

    test('throws TypeError when required name is missing', () {
      final json = <String, dynamic>{
        'headImage': 'img',
        'timestamp': '2026-01-01',
        'userId': 'u1',
      };

      expect(() => Conversation.fromJson(json), throwsA(isA<TypeError>()));
    });
  });

  group('Conversation.toJson', () {
    test('round-trips through toJson then fromJson', () {
      final original = _build(
        unreadCount: 4,
        chatType: 2,
        groupId: 'g-1',
        groupName: 'Family',
        draft: 'draft-x',
        isPinned: true,
        isMuted: false,
        lastMessage: 'last',
        targetUserId: 't-1',
      );

      final roundTripped = Conversation.fromJson(original.toJson());

      expect(roundTripped.name, original.name);
      expect(roundTripped.headImage, original.headImage);
      expect(roundTripped.lastMessage, original.lastMessage);
      expect(roundTripped.timestamp, original.timestamp);
      expect(roundTripped.userId, original.userId);
      expect(roundTripped.unreadCount, original.unreadCount);
      expect(roundTripped.chatType, original.chatType);
      expect(roundTripped.groupId, original.groupId);
      expect(roundTripped.groupName, original.groupName);
      expect(roundTripped.draft, original.draft);
      expect(roundTripped.isPinned, original.isPinned);
      expect(roundTripped.isMuted, original.isMuted);
      expect(roundTripped.targetUserId, original.targetUserId);
    });

    test('serializes all keys including null optionals', () {
      final json = _build().toJson();

      expect(json['name'], 'Alice');
      expect(json.containsKey('targetUserId'), isTrue);
      expect(json['targetUserId'], isNull);
      expect(json.containsKey('groupId'), isTrue);
      expect(json['groupId'], isNull);
    });
  });
}
