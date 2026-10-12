import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/call_history/call_history_controller.dart';

/// NP-03：通话记录显示裸号码。
///
/// 真机 device/72 实锤条目显示「18211068798」——`userName` 是登录账号
/// （手机号形态）。展示口径：昵称优先；只剩数字账号时兜底「用户+尾号4位」
/// （与 greeting displayName 兜底同口径），不泄漏裸号。
void main() {
  group('NP-03 callEntryDisplayName（纯函数）', () {
    test('有昵称 → 显示昵称', () {
      expect(
        callEntryDisplayName(
          userFullName: '壮哥',
          userName: '18211068798',
          userId: '1966369607918948352',
        ),
        '壮哥',
      );
    });

    test('无昵称、账号非纯数字 → 显示账号', () {
      expect(
        callEntryDisplayName(
          userFullName: null,
          userName: 'xzll测试008',
          userId: '1966369607918948353',
        ),
        'xzll测试008',
      );
    });

    test('无昵称、账号是纯数字 → 不泄漏，兜底「用户+尾号4位」', () {
      expect(
        callEntryDisplayName(
          userFullName: '',
          userName: '18211068798',
          userId: '1966369607918948352',
        ),
        '用户8352',
      );
    });

    test('用户信息缺失 → 兜底「用户+尾号4位」', () {
      expect(
        callEntryDisplayName(
          userFullName: null,
          userName: null,
          userId: '1966369607918948352',
        ),
        '用户8352',
      );
    });

    test('userId 不足 4 位 → 原样作为尾缀', () {
      expect(
        callEntryDisplayName(userFullName: null, userName: null, userId: '42'),
        '用户42',
      );
    });
  });
}
