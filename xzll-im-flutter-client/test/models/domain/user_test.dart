import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';

void main() {
  group('User.fromJson', () {
    test('parses all fields, converting createTime from epoch millis', () {
      // EpochDateTimeConverter produces a *local* DateTime, so compare by
      // millisecondsSinceEpoch (timezone-independent) instead of DateTime ==.
      final epochMs =
          DateTime.utc(2026, 1, 15, 0, 0, 0).millisecondsSinceEpoch;
      final json = <String, dynamic>{
        'id': 'u1',
        'userName': 'alice',
        'phone': '13800000000',
        'sex': 1,
        'avatar': 'http://avatar',
        'createTime': epochMs,
      };

      final u = User.fromJson(json);

      expect(u.id, 'u1');
      expect(u.userName, 'alice');
      expect(u.phone, '13800000000');
      expect(u.sex, 1);
      expect(u.avatar, 'http://avatar');
      expect(u.createTime!.millisecondsSinceEpoch, epochMs);
    });

    test('nullable fields become null when keys are absent', () {
      final u = User.fromJson({'id': 'u1', 'userName': 'alice'});

      expect(u.phone, isNull);
      expect(u.sex, isNull);
      expect(u.avatar, isNull);
      expect(u.createTime, isNull);
    });

    test('throws TypeError when required id is missing', () {
      expect(
        () => User.fromJson({'userName': 'alice'}),
        throwsA(isA<TypeError>()),
      );
    });

    test('throws TypeError when required userName is missing', () {
      expect(
        () => User.fromJson({'id': 'u1'}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('User.toJson', () {
    test('serializes createTime back to epoch millis (round-trip)', () {
      final original = User(
        id: 'u1',
        userName: 'alice',
        sex: 2,
        // local DateTime on purpose: converter outputs ms, fromJson rebuilds
        // a local DateTime, so equality is compared via millisecondsSinceEpoch.
        createTime: DateTime(2026, 3, 1, 12, 0, 0),
      );

      final json = original.toJson();

      expect(json['id'], 'u1');
      expect(json['userName'], 'alice');
      expect(json['sex'], 2);
      expect(
        json['createTime'],
        original.createTime!.millisecondsSinceEpoch,
      );

      final roundTripped = User.fromJson(json);
      expect(roundTripped.id, original.id);
      expect(roundTripped.userName, original.userName);
      expect(roundTripped.sex, original.sex);
      expect(
        roundTripped.createTime!.millisecondsSinceEpoch,
        original.createTime!.millisecondsSinceEpoch,
      );
    });

    test('createTime null is preserved as null in toJson', () {
      final json = User(id: 'u1', userName: 'alice').toJson();

      expect(json['createTime'], isNull);
    });
  });
}
