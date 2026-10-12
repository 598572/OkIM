import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/user_search_result.dart';

UserSearchResult _usr({
  int friendStatus = 0,
  bool canSendRequest = false,
  String userId = 'u1',
  String? userName,
  String? userFullName,
  int? sex,
}) {
  return UserSearchResult(
    userId: userId,
    userName: userName,
    userFullName: userFullName,
    sex: sex,
    friendStatus: friendStatus,
    canSendRequest: canSendRequest,
  );
}

void main() {
  group('UserSearchResult.fromJson', () {
    test('parses all fields from a complete json map', () {
      final json = <String, dynamic>{
        'userId': 'u1',
        'userName': 'alice',
        'userFullName': 'Alice Wang',
        'headImage': 'http://avatar',
        'sex': 1,
        'phoneHidden': '138****0000',
        'emailHidden': 'a***@b.com',
        'friendStatus': 1,
        'friendStatusText': '已是好友',
        'registerTime': '2026-01-15T00:00:00.000',
        'canSendRequest': true,
        'pendingRequestId': 'p-1',
      };

      final u = UserSearchResult.fromJson(json);

      expect(u.userId, 'u1');
      expect(u.userName, 'alice');
      expect(u.userFullName, 'Alice Wang');
      expect(u.headImage, 'http://avatar');
      expect(u.sex, 1);
      expect(u.phoneHidden, '138****0000');
      expect(u.emailHidden, 'a***@b.com');
      expect(u.friendStatus, 1);
      expect(u.friendStatusText, '已是好友');
      expect(u.registerTime, DateTime(2026, 1, 15));
      expect(u.canSendRequest, isTrue);
      expect(u.pendingRequestId, 'p-1');
    });

    test('friendStatus defaults to 0 when missing', () {
      final u = UserSearchResult.fromJson({'userId': 'u1', 'canSendRequest': true});
      expect(u.friendStatus, 0);
    });

    test('canSendRequest defaults to false when missing', () {
      expect(UserSearchResult.fromJson({'userId': 'u1'}).canSendRequest, isFalse);
    });

    test('optional fields become null when keys are absent', () {
      final u = UserSearchResult.fromJson({'userId': 'u1'});

      expect(u.userName, isNull);
      expect(u.userFullName, isNull);
      expect(u.headImage, isNull);
      expect(u.sex, isNull);
      expect(u.registerTime, isNull);
      expect(u.pendingRequestId, isNull);
    });

    test('throws TypeError when required userId is missing', () {
      expect(() => UserSearchResult.fromJson({}), throwsA(isA<TypeError>()));
    });
  });

  group('UserSearchResult getters', () {
    test('isStranger / isFriend / hasPendingRequest / isBlocked follow friendStatus', () {
      expect(_usr(friendStatus: 0).isStranger, isTrue);
      expect(_usr(friendStatus: 1).isFriend, isTrue);
      expect(_usr(friendStatus: 2).hasPendingRequest, isTrue);
      expect(_usr(friendStatus: 3).isBlocked, isTrue);
    });

    test('flags are mutually exclusive for the other statuses', () {
      final stranger = _usr(friendStatus: 0);
      expect(stranger.isFriend, isFalse);
      expect(stranger.hasPendingRequest, isFalse);
      expect(stranger.isBlocked, isFalse);

      final friend = _usr(friendStatus: 1);
      expect(friend.isStranger, isFalse);
      expect(friend.isBlocked, isFalse);
    });

    test('displayName prefers userFullName over userName over userId', () {
      expect(
        _usr(userName: 'n', userFullName: 'fn').displayName,
        'fn',
      );
      expect(_usr(userName: 'n').displayName, 'n');
      expect(_usr().displayName, 'u1');
    });

    test('sexText maps sex to 女 / 男 / 未知', () {
      expect(_usr(sex: 0).sexText, '女');
      expect(_usr(sex: 1).sexText, '男');
      expect(_usr(sex: 99).sexText, '未知');
      expect(_usr(sex: null).sexText, '未知');
    });
  });
}
