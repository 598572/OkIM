import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_view.dart';
import 'package:xzll_im_flutter_client/services/chat_background_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

import '../../helpers/chat_logic_test_helper.dart';
import '../../helpers/fake_imsdk_manager.dart';

/// 输入栏核心交互 widget test（分片 1 照稿）：
/// 输入文字 → 发送按钮点亮（替换 + 号）；清空 → 恢复 + 号；全程无红屏。
/// 同时钉聊天页 AppBar 品牌绿底白字（按稿）。
class _TestIMSDKManager extends FakeIMSDKManager {
  @override
  void notifyTyping(String userId, int type) {
    // 测试替身：不触 SDK 通道
  }
}

class _TestChatLogic extends ChatLogic {
  _TestChatLogic({super.imSdkManager, super.appData});

  @override
  void notifyTyping() {
    // 测试替身：跳过 3s typing 通知 timer（避免 pending timer 断言失败）
  }

  @override
  void onInit() {
    // 测试替身：跳过路由参数/消息加载/键盘监听，只保留输入框→发送按钮的接线
    conversation = c2cConversation();
    textController.addListener(() {
      hasInputText.value = textController.text.trim().isNotEmpty;
    });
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

  Future<ChatLogic> pumpChatView(WidgetTester tester) async {
    final fake = _TestIMSDKManager();
    Get.put<IMSDKManager>(fake);
    Get.put(ChatBackgroundService());
    final logic = Get.put<ChatLogic>(
      _TestChatLogic(imSdkManager: fake, appData: Get.find<AppData>()),
    );
    await tester.pumpWidget(const GetMaterialApp(home: ChatView()));
    await tester.pumpAndSettle();
    return logic;
  }

  testWidgets('输入文字点亮发送按钮，清空后恢复 + 号', (tester) async {
    await pumpChatView(tester);

    // 初始：无发送按钮，显示 + 号
    expect(find.byKey(const ValueKey('send_button')), findsNothing);
    expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);

    // 输入文字 → 发送按钮点亮
    await tester.enterText(find.byKey(const ValueKey('chat_input')), '你好');
    await tester.pump();
    expect(find.byKey(const ValueKey('send_button')), findsOneWidget);
    expect(find.byIcon(Icons.add_circle_outline), findsNothing);

    // 清空 → 恢复 + 号
    await tester.enterText(find.byKey(const ValueKey('chat_input')), '');
    await tester.pump();
    expect(find.byKey(const ValueKey('send_button')), findsNothing);
    expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);

    // 销毁树：dispose 输入框（光标闪烁 periodic timer）+ 按钮切换动画 timer
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('聊天页 AppBar 品牌绿底白字 + 空态按稿', (tester) async {
    await pumpChatView(tester);

    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.backgroundColor, OkColors.primary); // --ds-primary 品牌绿底
    expect(appBar.foregroundColor, Colors.white); // 白字白图标

    // 空态：大头像 + 名字 + 开始聊天吧
    expect(find.text('未知用户'), findsOneWidget);
    expect(find.text('开始聊天吧，发送第一条消息'), findsOneWidget);

    // 输入栏：语音切换 + 表情 + 附件面板入口齐全
    expect(find.byIcon(Icons.mic_none_outlined), findsOneWidget);
    expect(find.byIcon(Icons.emoji_emotions_outlined), findsOneWidget);

    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
