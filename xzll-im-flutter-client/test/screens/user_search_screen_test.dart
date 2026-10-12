import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/screens/user_search_screen.dart';

/// 添加好友页（照稿 s-addfriend）widget test：白卡搜索框 + 提示语 + 快捷 chips 渲染。
/// 不触发真实搜索接口（搜索逻辑由接口冒烟脚本覆盖）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.reset();
    Get.put<AppData>(AppData());
  });

  tearDown(() => Get.delete<AppData>(force: true));

  testWidgets('搜索卡渲染：搜索框 + 提示语 + 快捷 chips，无红屏', (tester) async {
    await tester.pumpWidget(const GetMaterialApp(home: UserSearchScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('添加好友'), findsOneWidget);
    expect(find.textContaining('搜索 OkIM'), findsOneWidget); // 全宽搜索框 hint（按钮已去除，回车搜索）
        expect(find.textContaining('需要发送验证申请'), findsOneWidget);
    expect(find.text('扫一扫'), findsOneWidget);
    expect(find.text('我的二维码'), findsOneWidget);
  });
}
