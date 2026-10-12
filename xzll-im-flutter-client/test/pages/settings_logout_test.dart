import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/pages/settings_page.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/theme/theme_controller.dart';

import '../helpers/fake_imsdk_manager.dart';

/// REQ-FIX-009（改动点 1）：登出流程必须断开 IM WebSocket，
/// 否则 im-auth 删 token 后 WS 仍心跳，im-connect 活跃连接不清（僵尸连接）。
void main() {
  testWidgets('登出流程：IMSDKManager.disconnect 被调用，无红屏', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.put(AppData());
    Get.put(ThemeController());
    final fakeManager = FakeIMSDKManager();
    Get.put<IMSDKManager>(fakeManager);

    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: RouterName.login,
            page: () => const Scaffold(body: Text('login-page')),
          ),
        ],
        home: SettingsPage(),
      ),
    );

    // 1. 滚动到「退出登录」按钮（页面较长，按钮在 viewport 外）并打开确认框
    await tester.ensureVisible(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();

    // 2. 确认退出
    await tester.tap(find.text('确定'));
    await tester.pump(); // 关确认框
    await tester.pump(); // loading 对话框出现
    // 测试环境 HTTP 被 flutter_test mock 为 400：AuthService.logout 返回 false，
    // 走「服务器登出失败，但已清除本地登录状态」分支（同样必须断开 WS）
    await tester.pump(const Duration(milliseconds: 100)); // HTTP 完成 → 关 loading + 清状态 + 跳转
    await tester.pump(const Duration(milliseconds: 300)); // 路由动画
    await tester.pump(const Duration(seconds: 4)); // snackbar 自动关闭定时器到期
    await tester.pumpAndSettle();

    expect(fakeManager.disconnectCalls, 1,
        reason: '登出必须调用 IMSDKManager.disconnect 断开 WS，否则登出后仍为僵尸连接');
    expect(find.text('login-page'), findsOneWidget); // 已跳转登录页
    expect(tester.takeException(), isNull); // 全程无红屏
  });
}
