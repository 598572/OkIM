import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request_push_message.dart';

void main() {
  group('FriendRequestPushMessage.fromJson', () {
    test('parses all fields from a complete json map', () {
      final json = <String, dynamic>{
        'pushType': 1,
        'requestId': 'req-1',
        'fromUserId': '1001',
        'fromUserName': 'Alice',
        'fromUserAvatar': 'http://avatar',
        'toUserId': '1002',
        'requestMessage': 'hi',
        'status': 0,
        'statusText': '待处理',
        'handleTime': '2026-04-02T10:00:00.000',
        'createTime': '2026-04-01T09:00:00.000',
        'pushTitle': 'title',
        'pushContent': 'content',
      };

      final m = FriendRequestPushMessage.fromJson(json);

      expect(m.pushType, 1);
      expect(m.requestId, 'req-1');
      expect(m.fromUserId, '1001');
      expect(m.fromUserName, 'Alice');
      expect(m.fromUserAvatar, 'http://avatar');
      expect(m.toUserId, '1002');
      expect(m.requestMessage, 'hi');
      expect(m.status, 0);
      expect(m.statusText, '待处理');
      expect(m.handleTime, DateTime(2026, 4, 2, 10, 0, 0));
      expect(m.createTime, DateTime(2026, 4, 1, 9, 0, 0));
      expect(m.pushTitle, 'title');
      expect(m.pushContent, 'content');
    });

    test('nullable fields become null when keys are absent', () {
      final json = <String, dynamic>{
        'pushType': 2,
        'requestId': 'req-1',
        'fromUserId': '1001',
        'toUserId': '1002',
        'status': 1,
        'createTime': '2026-04-01T09:00:00.000',
      };

      final m = FriendRequestPushMessage.fromJson(json);

      expect(m.fromUserName, isNull);
      expect(m.fromUserAvatar, isNull);
      expect(m.requestMessage, isNull);
      expect(m.statusText, isNull);
      expect(m.handleTime, isNull);
      expect(m.pushTitle, isNull);
      expect(m.pushContent, isNull);
    });

    test('throws TypeError when required createTime is missing', () {
      final json = <String, dynamic>{
        'pushType': 1,
        'requestId': 'req-1',
        'fromUserId': '1001',
        'toUserId': '1002',
        'status': 0,
      };

      expect(
        () => FriendRequestPushMessage.fromJson(json),
        throwsA(isA<TypeError>()),
      );
    });

    test('throws TypeError when required status is missing', () {
      final json = <String, dynamic>{
        'pushType': 1,
        'requestId': 'req-1',
        'fromUserId': '1001',
        'toUserId': '1002',
        'createTime': '2026-04-01T09:00:00.000',
      };

      expect(
        () => FriendRequestPushMessage.fromJson(json),
        throwsA(isA<TypeError>()),
      );
    });

    test('throws FormatException when createTime is not a valid date string', () {
      final json = <String, dynamic>{
        'pushType': 1,
        'requestId': 'req-1',
        'fromUserId': '1001',
        'toUserId': '1002',
        'status': 0,
        'createTime': 'not-a-date',
      };

      expect(
        () => FriendRequestPushMessage.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });
  });

  // Note: FriendRequestPushMessage exposes fromJson only (no toJson), so no
  // serialization round-trip is possible here. Field mapping is covered above
  // via fromJson; flag parsing is covered below.

  group('FriendRequestPushMessage flag getters', () {
    FriendRequestPushMessage build(int pushType) => FriendRequestPushMessage(
      pushType: pushType,
      requestId: 'r',
      fromUserId: 'a',
      toUserId: 'b',
      status: 0,
      createTime: DateTime(2026, 1, 1),
    );

    test('isNewRequest is true only when pushType == 1', () {
      final m = build(1);
      expect(m.isNewRequest, isTrue);
      expect(m.isHandleResult, isFalse);
    });

    test('isHandleResult is true only when pushType == 2', () {
      final m = build(2);
      expect(m.isHandleResult, isTrue);
      expect(m.isNewRequest, isFalse);
    });

    test('neither flag is true for any other pushType', () {
      final m = build(3);
      expect(m.isNewRequest, isFalse);
      expect(m.isHandleResult, isFalse);
    });
  });
}
