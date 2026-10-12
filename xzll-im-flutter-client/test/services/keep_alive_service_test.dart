import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/services/keep_alive_service.dart';

/// CH7W-003 保活 A+B 判定契约：
/// A 前台服务——仅 Android 且已登录才启动（iOS 无前台服务概念）；
/// B 电池优化引导——仅 Android 且首次（SP 未记忆）才弹。
void main() {
  group('A 前台服务 shouldStart', () {
    test('Android + 已登录 → 启动', () {
      expect(
        KeepAliveService.shouldStart(isAndroid: true, loggedIn: true),
        isTrue,
      );
    });

    test('未登录 → 不启动（登出即停服务）', () {
      expect(
        KeepAliveService.shouldStart(isAndroid: true, loggedIn: false),
        isFalse,
      );
    });

    test('iOS → 不启动（无前台服务概念，走 APNs）', () {
      expect(
        KeepAliveService.shouldStart(isAndroid: false, loggedIn: true),
        isFalse,
      );
    });
  });

  group('B 电池优化引导 shouldRequestBatteryHint', () {
    test('Android 首次 → 弹', () {
      expect(
        KeepAliveService.shouldRequestBatteryHint(
            isAndroid: true, alreadyHinted: false),
        isTrue,
      );
    });

    test('已引导过 → 不再弹（一次语义）', () {
      expect(
        KeepAliveService.shouldRequestBatteryHint(
            isAndroid: true, alreadyHinted: true),
        isFalse,
      );
    });

    test('iOS → 不弹', () {
      expect(
        KeepAliveService.shouldRequestBatteryHint(
            isAndroid: false, alreadyHinted: false),
        isFalse,
      );
    });
  });
}
