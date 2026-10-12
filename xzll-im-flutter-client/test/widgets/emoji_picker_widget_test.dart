import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/emoji/emoji_picker_widget.dart';

/// CH7W-024 表情面板 tab 高亮：Colors.purple → 品牌主色 OkColors.primary。
/// CH7W-063 表情面板系统性美化：tab 从彩色 emoji 字符改为统一灰度系的
/// Material 图标（随选中态自动染主色/次级色），选中标签从底部细线指示条
/// 改为微信式白底圆角色块托住图标；tab 栏吃掉底部安全区紧贴屏幕底。
void main() {
  Future<void> pumpPicker(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmojiPickerWidget(
            onEmojiSelected: (_) {},
            onBackspacePressed: () {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('CH7W-024+063 tab 染色契约：选中主色/未选下次级，指示器为白底圆角块', (tester) async {
    await pumpPicker(tester);

    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(
      tabBar.labelColor,
      OkColors.primary,
      reason: '选中 tab 图标色必须为品牌主色，不是 Colors.purple',
    );
    expect(tabBar.unselectedLabelColor, OkColors.textSecondary);
    // 微信式选中标签：白色圆角块托住图标（不再是 primary 细线指示条）
    final shape = tabBar.indicator;
    expect(shape, isA<ShapeDecoration>(),
        reason: 'CH7W-063 选中标签必须为白底圆角块（ShapeDecoration），'
            '不再是旧版下划线指示条');
    final deco = shape as ShapeDecoration;
    expect(deco.color, OkColors.surface,
        reason: '选中标签块应为 surface 白，在 bgNav 上形成微差托底');
    expect(tester.takeException(), isNull);
  });

  testWidgets('CH7W-042 tab 栏容器背景/分隔线/退格键仍为 Ok 令牌', (tester) async {
    await pumpPicker(tester);

    // 底部 tab 栏容器（48 高）背景必须是语义背景令牌而非 Colors.grey[100]
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == OkColors.bgNav,
      ),
      findsOneWidget,
      reason: 'tab 栏容器背景应为 OkColors.bgNav，不是 Colors.grey[100]',
    );
    // 退格图标 = 次级文字令牌
    final backspace = tester.widget<Icon>(
      find.byIcon(Icons.backspace_outlined),
    );
    expect(backspace.color, OkColors.textSecondary);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CH7W-063 分类 tab 使用 Material 图标而非彩色 emoji 字符', (tester) async {
    await pumpPicker(tester);

    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    for (final tab in tabBar.tabs.cast<Tab>()) {
      expect(tab.child, isA<Icon>(),
          reason: 'tab 必须是可被选中态染色的 Material 图标；'
              '彩色 emoji 字符无法统一视觉是「键盘有点丑」的主因之一');
    }
    expect(tester.takeException(), isNull);
  });
}
