import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/discover_logic.dart';
import 'package:xzll_im_flutter_client/screens/discover/discover_view.dart';

/// 发现页入口菜单改版（照稿 docs/design/ch07-okim-prototype.html 发现页）：
/// 7 入口 = 朋友圈/看一看/话题广场/一起打卡/附近的人/群广场/扫一扫；
/// 移除 直播/漂流瓶/闪聊/交友。
void main() {
  const keepTitles = ['朋友圈', '看一看', '话题广场', '一起打卡', '附近的人', '群广场', '扫一扫'];
  const removedTitles = ['直播', '漂流瓶', '闪聊', '交友'];

  setUp(Get.reset);
  tearDown(Get.reset);

  Future<void> pumpDiscover(WidgetTester tester) async {
    Get.put(DiscoverLogic());
    await tester.pumpWidget(GetMaterialApp(home: DiscoverView()));
  }

  testWidgets('发现页渲染 7 个入口，且无 4 个被移除入口，无红屏', (tester) async {
    await pumpDiscover(tester);

    for (final title in keepTitles) {
      expect(find.text(title), findsOneWidget, reason: '入口「$title」必须存在');
    }
    for (final title in removedTitles) {
      expect(find.text(title), findsNothing, reason: '入口「$title」必须移除');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('扫一扫入口跳转扫码页（已接线），不崩溃', (tester) async {
    Get.put(DiscoverLogic());
    await tester.pumpWidget(
      GetMaterialApp(
        home: DiscoverView(),
        getPages: [
          GetPage(
            name: '/scan',
            page: () => const Scaffold(body: Center(child: Text('scan-stub'))),
          ),
        ],
      ),
    );

    await tester.tap(find.text('扫一扫'));
    await tester.pumpAndSettle();

    expect(find.text('scan-stub'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
