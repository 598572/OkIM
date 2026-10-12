import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';

// REQ-NEW-003 备注：Friend model 的 remark 解析 + displayName 优先级
void main() {
  group('Friend.remark 解析', () {
    test('fromJson 解析 remark 字段', () {
      final m = Friend.fromJson({'friendId': '1002', 'remark': '妈妈'});
      expect(m.remark, '妈妈');
    });

    test('fromJson 带 remark 后 toJson 可回读', () {
      final m = Friend.fromJson({
        'friendId': '1002',
        'friendName': 'nick',
        'friendFullName': '张三',
        'remark': '妈妈',
      });
      expect(m.toJson()['remark'], '妈妈');
      expect(m.toJson()['friendFullName'], '张三');
    });

    test('json 无 remark 键时 remark 为 null', () {
      final m = Friend.fromJson({'friendId': '1002', 'friendName': 'nick'});
      expect(m.remark, isNull);
      expect(m.toJson()['remark'], isNull);
    });

    test('json remark 为 null 时 remark 为 null', () {
      final m = Friend.fromJson({'friendId': '1002', 'remark': null});
      expect(m.remark, isNull);
    });
  });

  group('Friend.displayName 优先级', () {
    test('有 remark 时优先 remark（remark > fullName）', () {
      final m = Friend.fromJson({
        'friendId': '1002',
        'friendName': 'nick',
        'friendFullName': '张三',
        'remark': '妈妈',
      });
      expect(m.displayName, '妈妈');
    });

    test('无 remark 时 fullName > name > friendId', () {
      expect(
        Friend.fromJson({
          'friendId': '1002',
          'friendName': 'nick',
          'friendFullName': '张三',
        }).displayName,
        '张三',
      );
      expect(
        Friend.fromJson({'friendId': '1002', 'friendName': 'nick'}).displayName,
        'nick',
      );
      expect(Friend.fromJson({'friendId': '1002'}).displayName, '1002');
    });

    test('remark 为空串时回退 friendFullName', () {
      final m = Friend.fromJson({
        'friendId': '1002',
        'friendFullName': '张三',
        'remark': '',
      });
      expect(m.displayName, '张三');
    });

    test('remark 为空白串时回退 friendFullName', () {
      final m = Friend.fromJson({
        'friendId': '1002',
        'friendFullName': '张三',
        'remark': '   ',
      });
      expect(m.displayName, '张三');
    });

    test('remark 为空串且无 fullName 时回退 friendName', () {
      final m = Friend.fromJson({
        'friendId': '1002',
        'friendName': 'nick',
        'remark': '',
      });
      expect(m.displayName, 'nick');
    });

    test('remark 为空串且 fullName/name 均无时回退 friendId', () {
      final m = Friend.fromJson({'friendId': '1002', 'remark': ''});
      expect(m.displayName, '1002');
    });
  });

  group('Friend.userStatus 解析（user-status-sync）', () {
    test('fromJson 解析 userStatus 展示值（服务端已归一化 0-5）', () {
      final m = Friend.fromJson({
        'friendId': '1002',
        'friendName': 'nick',
        'online': true,
        'userStatus': 4,
      });
      expect(m.userStatus, 4);
      expect(m.online, true);
    });

    test('fromJson 无 userStatus 键时为 null（老服务端未透出，渲染走 online 兜底）',
        () {
      final m = Friend.fromJson({'friendId': '1002', 'online': true});
      expect(m.userStatus, isNull);
    });

    test('userStatus=0（默认在线）解析为 0 并 toJson 可回读', () {
      final m = Friend.fromJson({
        'friendId': '1002',
        'online': true,
        'userStatus': 0,
      });
      expect(m.userStatus, 0);
      expect(m.toJson()['userStatus'], 0);
    });

    test('fromJson 数值类型兼容（num → int）', () {
      final m = Friend.fromJson({
        'friendId': '1002',
        'userStatus': 5.0,
      });
      expect(m.userStatus, 5);
    });
  });
}
