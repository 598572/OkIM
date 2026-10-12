import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/screens/discover/deco/deco_view.dart';
import 'package:xzll_im_flutter_client/theme/theme_controller.dart';

/// 装扮中心 widget 测试（D5）：4+4 选择卡片渲染 + 点选即时调 setSkin/setBg + 无红屏
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.put(ThemeController());
  });

  tearDown(() {
    Get.reset();
  });

  Future<void> pumpDeco(WidgetTester tester) async {
    // 放大视口：8 张选择卡片全部可见，避免背景区卡片在默认 800x600 外点不到
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const GetMaterialApp(
        home: DecoView(),
      ),
    );
    await tester.pump();
  }

  testWidgets('4 款气泡皮肤 + 4 款聊天背景卡片渲染，无红屏', (tester) async {
    await pumpDeco(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('聊天气泡皮肤'), findsOneWidget);
    // 「聊天背景」= 1 个分组标题 + 4 张背景卡预览文案
    expect(find.text('聊天背景'), findsNWidgets(5));
    for (final label in ['默认青绿', '海盐蓝', '气泡紫', '深空黑']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final label in ['默认米灰', '薄荷', '暖沙', '雾蓝']) {
      expect(find.text(label), findsOneWidget);
    }
    // 默认 skin=green + bg=def 已应用
    expect(find.text('✓ 使用中'), findsNWidgets(2));
    expect(find.text('已应用'), findsNWidgets(2));
    expect(find.text('点击应用'), findsNWidgets(6));
    expect(find.text('装扮对全部会话生效 · 已保存到本地'), findsOneWidget);
  });

  testWidgets('点选气泡紫：ThemeController.setSkin 即时生效 + toast', (tester) async {
    await pumpDeco(tester);
    final theme = Get.find<ThemeController>();

    await tester.tap(find.text('气泡紫'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(theme.skin.value, BubbleSkin.purple);
    expect(find.text('已切换气泡皮肤'), findsOneWidget);
    // 使用中徽标移动到紫色卡片
    expect(find.text('✓ 使用中'), findsNWidgets(2));
  });

  testWidgets('点选薄荷背景：ThemeController.setBg 即时生效 + toast', (tester) async {
    await pumpDeco(tester);
    final theme = Get.find<ThemeController>();

    await tester.tap(find.text('薄荷'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(theme.bg.value, ChatBg.mint);
    expect(find.text('已切换聊天背景'), findsOneWidget);
  });

  testWidgets('持久化：换肤后 okim_deco 写入 JSON {skin, bg}', (tester) async {
    await pumpDeco(tester);
    final theme = Get.find<ThemeController>();

    theme.setSkin(BubbleSkin.dark);
    theme.setBg(ChatBg.sand);
    await tester.pump();

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('okim_deco');
    expect(raw, isNotNull);
    expect(raw, contains('"skin":"dark"'));
    expect(raw, contains('"bg":"sand"'));
  });
}
