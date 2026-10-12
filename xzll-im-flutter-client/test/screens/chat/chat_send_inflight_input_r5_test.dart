import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_view.dart';
import 'package:xzll_im_flutter_client/services/chat_background_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../helpers/chat_logic_test_helper.dart';
import '../../helpers/fake_imsdk_manager.dart';

/// PP-081（P1）：发送在途时输入被静默丢弃。
///
/// `chat_logic.sendTextMessage` 开头是 `if (isSending.value) return;`（**静默丢弃**），
/// 而 `chat_view._sendMessage()` 原先不 await、**无条件** `textController.clear()`。
/// 媒体消息发送中 `isSending` 会长时间置 true（`_sendMessageByType` 上传期间），
/// 此时用户输入文本点发送 → 消息没发出去、输入框却被清空 = **内容静默丢失**。
///
/// 验收（B-R5-4 方案）：在途时禁止发送并且**输入内容不得静默丢失**。
class _SpyChatLogic extends ChatLogic {
  _SpyChatLogic({super.imSdkManager, super.appData});

  /// 被真正调用发送的次数（用计数代替真实发送，避免触发网络/提示噪音）
  int sendCalls = 0;

  @override
  void notifyTyping() {}

  @override
  Future<void> sendTextMessage(String content) async => sendCalls++;

  @override
  Future<void> sendReplyMessage(String content) async => sendCalls++;

  @override
  void onInit() {
    conversation = c2cConversation();
    textController.addListener(() {
      hasInputText.value = textController.text.trim().isNotEmpty;
    });
    groupStatusReady.value = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _SpyChatLogic logic;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.reset();
    Get.put(AppData()..user.value = testUser());
    Get.put<IMSDKManager>(FakeIMSDKManager());
    Get.put(ChatBackgroundService());
    logic = _SpyChatLogic(
        imSdkManager: FakeIMSDKManager(), appData: Get.find<AppData>());
    Get.put<ChatLogic>(logic);
  });
  tearDown(() => Get.reset());

  Future<void> pumpChat(WidgetTester tester) async {
    await tester.pumpWidget(const GetMaterialApp(home: ChatView()));
    await tester.pumpAndSettle();
  }

  testWidgets('发送在途时点发送 → 不真发、且输入不得被清空', (tester) async {
    await pumpChat(tester);

    await tester.enterText(
        find.byKey(const ValueKey('chat_input')), '这条不能被吞掉');
    await tester.pump();
    expect(find.byKey(const ValueKey('send_button')), findsOneWidget);

    // 模拟「上一条（媒体）消息还在发」：isSending 已置位
    logic.isSending.value = true;
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('send_button')));
    await tester.pump();

    expect(logic.sendCalls, 0, reason: 'PP-081：在途时不该再发起一次发送');
    expect(
      logic.textController.text,
      '这条不能被吞掉',
      reason: 'PP-081：在途时发送被拦下，输入必须原样保留，不能静默清空',
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('不在途时发送 → 正常发出并清空输入（守卫不得误伤）', (tester) async {
    await pumpChat(tester);

    await tester.enterText(find.byKey(const ValueKey('chat_input')), '正常发送');
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('send_button')));
    await tester.pump();

    expect(logic.sendCalls, 1, reason: '正常路径必须真的发起发送');
    expect(logic.textController.text, '',
        reason: '正常路径仍应在发送后清空输入（原行为不变）');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
