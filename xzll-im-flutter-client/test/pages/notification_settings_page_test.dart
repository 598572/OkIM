import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/pages/notification_settings_page.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// CH7W-012 / CH7W-036：通知设置页。
///
/// - CH7W-012：总开关打开不得强制重置子开关（微信行为：子开关独立记忆）。
/// - CH7W-036：页面全部走 Ok 设计令牌（无裸 Colors.*），保存失败有 OkToast 反馈
///   （不再静默、不再用裸 Get.snackbar）。
///
/// 测试环境 HTTP 恒 400（flutter_test mock）：加载返回 null 走默认值，
/// 保存必然失败 → 稳定触发失败分支。
SwitchListTile _mainSwitch(WidgetTester tester) =>
    tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '接收新消息通知'));
SwitchListTile _groupSwitch(WidgetTester tester) =>
    tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '群聊消息通知'));
SwitchListTile _c2cSwitch(WidgetTester tester) =>
    tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '私聊消息通知'));

void main() {
  Future<void> pumpPage(WidgetTester tester) async {
    Get.testMode = true;
    Get.reset();
    await tester.pumpWidget(
      GetMaterialApp(home: NotificationSettingsPage()),
    );
    // 等 onInit 异步加载（HTTP 400 返回 null）结束
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
  }

  /// 点击开关并等待保存完成 + toast 生命周期结束。
  /// 测试环境保存必失败会弹 OkToast，其 barrier 吸收指针会拦截后续点击，
  /// 必须先等 toast 自动消失（2s）再进入下一步。
  Future<void> tapSwitch(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pump(); // Obx 更新 + 发起保存
    await tester.pump(const Duration(milliseconds: 100)); // HTTP 完成 → toast
    await tester.pumpAndSettle(); // toast 进入动画
    await tester.pump(const Duration(seconds: 3)); // toast 2s 自动消失
    await tester.pumpAndSettle();
  }

  testWidgets('CH7W-036 页面渲染无红屏，全部走 Ok 令牌', (tester) async {
    await pumpPage(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('新消息通知'), findsOneWidget);
    expect(find.text('接收新消息通知'), findsOneWidget);
    expect(find.text('群聊消息通知'), findsOneWidget);
    expect(find.text('私聊消息通知'), findsOneWidget);
    expect(find.text('免打扰模式'), findsOneWidget);
    expect(find.text('通知预览样式'), findsOneWidget);

    // 无裸 Colors.green / Colors.white：开关激活色必须引用 OkColors.primary
    final tiles =
        tester.widgetList<SwitchListTile>(find.byType(SwitchListTile));
    expect(tiles.isNotEmpty, isTrue);
    for (final tile in tiles) {
      expect(tile.activeColor, OkColors.primary,
          reason: '开关激活色必须用 OkColors.primary，禁止裸 Colors.green');
    }
    final appBar =
        tester.widget<AppBar>(find.byType(AppBar).first);
    expect(appBar.backgroundColor, OkColors.bgNav,
        reason: 'AppBar 背景必须用 OkColors.bgNav，对齐 settings_page 同款样式');

    Get.reset();
  });

  testWidgets('CH7W-012 关群聊→关总→开总→群聊子开关仍关（独立记忆）', (tester) async {
    await pumpPage(tester);

    // 1. 关群聊子开关（私聊保持开）
    await tapSwitch(tester, find.widgetWithText(SwitchListTile, '群聊消息通知'));
    expect(_groupSwitch(tester).value, isFalse, reason: '群聊子开关应已关闭');

    // 2. 关总开关
    await tapSwitch(tester, find.widgetWithText(SwitchListTile, '接收新消息通知'));
    expect(_mainSwitch(tester).value, isFalse, reason: '总开关应已关闭');

    // 3. 开总开关
    await tapSwitch(tester, find.widgetWithText(SwitchListTile, '接收新消息通知'));

    // 4. 总开关恢复，但用户关闭过的群聊子开关不得被静默改回
    expect(_mainSwitch(tester).value, isTrue, reason: '总开关应已开启');
    expect(_groupSwitch(tester).value, isFalse,
        reason: '打开总开关不得把群聊子开关强制重置为开');
    expect(_c2cSwitch(tester).value, isTrue,
        reason: '未动过的私聊子开关保持开');
    expect(tester.takeException(), isNull);

    Get.reset();
  });

  testWidgets('CH7W-012 镜像：全开→关总→开总→子开关仍开（不被静默关闭）', (tester) async {
    await pumpPage(tester);

    await tapSwitch(tester, find.widgetWithText(SwitchListTile, '接收新消息通知'));
    await tapSwitch(tester, find.widgetWithText(SwitchListTile, '接收新消息通知'));

    expect(_mainSwitch(tester).value, isTrue);
    expect(_groupSwitch(tester).value, isTrue,
        reason: '关闭再打开总开关不得把开着的群聊子开关静默关闭');
    expect(_c2cSwitch(tester).value, isTrue,
        reason: '关闭再打开总开关不得把开着的私聊子开关静默关闭');
    expect(tester.takeException(), isNull);

    Get.reset();
  });

  testWidgets('CH7W-036 保存失败有 OkToast 反馈（无裸 SnackBar、不静默）', (tester) async {
    await pumpPage(tester);

    // flutter_test 环境 HTTP 恒 400：保存必然失败
    await tester.tap(find.widgetWithText(SwitchListTile, '免打扰模式'));
    await tester.pump(); // Obx 更新 + 发起保存
    await tester.pump(const Duration(milliseconds: 100)); // HTTP 完成
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // 失败反馈统一 OkToast（黑底红叉），禁止裸 Get.snackbar
    expect(find.byType(SnackBar), findsNothing,
        reason: '保存失败反馈应统一走 OkToast，不用裸 Get.snackbar');
    expect(find.text('设置保存失败，请重试'), findsOneWidget);

    // 清 toast 自动消失定时器
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    Get.reset();
  });
}
