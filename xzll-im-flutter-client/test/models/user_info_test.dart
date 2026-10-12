import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';

/// UserInfo 模型解析（user-status-sync：手动状态 userStatus 0-5）
void main() {
  group('UserInfo.userStatus 解析', () {
    test('fromJson 解析 userStatus（profile/me 返回原始手动状态）', () {
      final u = UserInfo.fromJson({
        'userId': 'u1',
        'userName': 'nick',
        'userFullName': '张三',
        'userStatus': 4,
      });
      expect(u.userStatus, 4);
    });

    test('fromJson 无 userStatus 键时为 null', () {
      final u = UserInfo.fromJson({'userId': 'u1', 'userName': 'nick'});
      expect(u.userStatus, isNull);
    });

    test('userStatus=0（默认在线）解析为 0 并 toJson 可回读', () {
      final u = UserInfo.fromJson({
        'userId': 'u1',
        'userName': 'nick',
        'userStatus': 0,
      });
      expect(u.userStatus, 0);
      expect(u.toJson()['userStatus'], 0);
    });

    test('fromJson 数值类型兼容（num → int）', () {
      final u = UserInfo.fromJson({
        'userId': 'u1',
        'userName': 'nick',
        'userStatus': 5.0,
      });
      expect(u.userStatus, 5);
    });

    test('copyWith 更新 userStatus 且不影响其他字段', () {
      final u = UserInfo.fromJson({
        'userId': 'u1',
        'userName': 'nick',
        'userFullName': '张三',
        'userStatus': 5,
      });
      final updated = u.copyWith(userStatus: 1);
      expect(updated.userStatus, 1);
      expect(updated.userFullName, '张三');
      expect(updated.userId, 'u1');
    });
  });
}
