import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/kankan/kankan_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/kankan/kankan_view.dart';

/// 看一看页面 widget 测试（微信级：删 mock 种子后整页空态 + 登记文案，无红屏）。
void main() {
  setUp(() {
    Get.testMode = true;
    Get.put(KankanController());
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets('渲染空态「暂无内容」+ 登记文案，无红屏', (tester) async {
    await tester.pumpWidget(
      const GetMaterialApp(home: KankanView()),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('看一看'), findsOneWidget);
    expect(find.text('暂无内容'), findsOneWidget);
    expect(find.text('看一看内容服务建设中，敬请期待'), findsOneWidget);
    // mock 种子文章不应再出现
    expect(find.text('一个人生活久了，会变成什么样'), findsNothing);
    expect(find.text('系统推荐'), findsNothing);
  });
}
