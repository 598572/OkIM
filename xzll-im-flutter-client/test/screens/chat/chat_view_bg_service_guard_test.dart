import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/services/chat_background_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_view.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';

import '../../helpers/chat_logic_test_helper.dart';
import '../../helpers/fake_imsdk_manager.dart';

/// 2026-09-20 Web 端灰屏回归钉：聊天页 build 曾硬引用 ChatBackgroundService，
/// web 端服务未注册 → build 抛 not found → release 包整页灰屏。
/// 本测试钉住「服务未注册时聊天页必须可正常构建」（isRegistered 防御路径）。
class _TestChatLogic extends ChatLogic {
  _TestChatLogic({required super.imSdkManager, required super.appData});

  @override
  void onInit() {
    // 测试替身：跳过路由参数/消息加载/键盘监听，只验证页面可构建
    conversation = c2cConversation();
    groupStatusReady.value = true;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.put(AppData());
  });

  tearDown(() => Get.reset());

  testWidgets('ChatBackgroundService 未注册（web 场景）时聊天页不抛错', (tester) async {
    Get.put<IMSDKManager>(FakeIMSDKManager());
    // 故意不注册 ChatBackgroundService
    expect(Get.isRegistered<ChatBackgroundService>(), isFalse);

    Get.put<ChatLogic>(
      _TestChatLogic(
        imSdkManager: Get.find<IMSDKManager>(),
        appData: Get.find<AppData>(),
      ),
    );
    await tester.pumpWidget(const GetMaterialApp(home: ChatView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
