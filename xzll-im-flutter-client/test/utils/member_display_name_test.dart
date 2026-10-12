import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/member_display_name.dart';

/// fix-group-profile-at 批次B：memberDisplayName 四档 fallback。
void main() {
  group('memberDisplayName', () {
    test('全有则优先 nickname', () {
      expect(
        memberDisplayName({
          'nickname': '群昵称',
          'userFullName': '全称',
          'userName': 'acc',
          'userId': '1001'
        }),
        '群昵称',
      );
    });

    test('nickname 缺失退化到 userFullName', () {
      expect(
        memberDisplayName({'userFullName': '全称', 'userName': 'acc', 'userId': '1001'}),
        '全称',
      );
    });

    test('nickname 与 userFullName 缺失退化到 userName', () {
      expect(
        memberDisplayName({'userName': 'acc', 'userId': '1001'}),
        'acc',
      );
    });

    test('仅 userId 时展示 userId（非空串）', () {
      expect(memberDisplayName({'userId': '1001'}), '1001');
    });

    test('全缺失返回空串', () {
      expect(memberDisplayName({}), '');
    });

    test('空字符串视为缺失（跳过空 nickname 用 userFullName）', () {
      expect(
        memberDisplayName({'nickname': '', 'userFullName': '全称', 'userId': '1001'}),
        '全称',
      );
    });
  });
}
