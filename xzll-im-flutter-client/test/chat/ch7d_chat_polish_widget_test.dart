import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_message_list_body.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

/// ch7d 片1 聊天页深层交互 widget test（照稿）：
/// 大表情 [stk:] 气泡 / 送达状态机（fail 红时钟）/ 时间分割线 /
/// reaction 角标（本地闭环）/ 长按 420ms 触发消息操作。
class MockIMSDKManager extends Mock implements IMSDKManager {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockIMSDKManager mockSdk;
  late ChatLogic logic;

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');
    final appData = AppData()..user.value = testUser();
    mockSdk = MockIMSDKManager();
    logic = ChatLogic(imSdkManager: mockSdk, appData: appData);
    logic.conversation = c2cConversation();
  });
  tearDown(() => Get.reset());

  Widget wrapBody(Widget child) => GetMaterialApp(
        home: Scaffold(body: SizedBox(width: 600, height: 800, child: child)),
      );

  ChatMessageListBody buildListBody({
    void Function(BuildContext, ChatMessage)? onLongPress,
  }) =>
      ChatMessageListBody(
        controller: logic,
        onLongPressMessage: onLongPress ?? (_, __) {},
        onReplyQuoteTap: (_) {},
        extractImageUrl: (_) => null,
      );

  testWidgets('大表情 [stk:🎉]：44px emoji、无红屏', (tester) async {
    logic.messages.add(makeMessage().copyWith(
          msgId: 's1',
          content: '[stk:🎉]',
          status: MessageStatus.serverReceived,
        ));
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pumpAndSettle();

    final sticker = tester.widget<Text>(find.text('🎉'));
    expect(sticker.style?.fontSize, 44);
    expect(tester.takeException(), isNull);
  });

  testWidgets('普通文本不触发大表情渲染', (tester) async {
    logic.messages.add(makeMessage().copyWith(
          msgId: 's1',
          content: '你好',
          status: MessageStatus.serverReceived,
        ));
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pumpAndSettle();
    expect(find.text('你好'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发送失败：红时钟（schedule 图标）', (tester) async {
    logic.messages.add(makeMessage().copyWith(
          msgId: 's1',
          status: MessageStatus.fail,
        ));
    await tester.pumpWidget(wrapBody(ChatMessageListBody(
      controller: logic,
      onLongPressMessage: (_, __) {},
      onReplyQuoteTap: (_) {},
      extractImageUrl: (_) => null,
      // MessageBubble 内 onRetry 由 list body 固定接 controller.retryMessage，
      // 这里断言视觉态即可（重试链路已有 message_merger_status_test 覆盖）
    )));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.schedule), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('时间分割线：相邻消息间隔 >5 分钟时插入居中分割线', (tester) async {
    final now = DateTime(2026, 8, 24, 12, 0, 0);
    logic.messages.add(makeMessage().copyWith(
          msgId: 's1',
          status: MessageStatus.serverReceived,
          timestamp: now.subtract(const Duration(minutes: 10)),
        ));
    logic.messages.add(makeMessage().copyWith(
          clientMsgId: 'c2',
          msgId: 's2',
          status: MessageStatus.serverReceived,
          timestamp: now,
        ));
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pumpAndSettle();

    // 两条消息 → 只有较新一条上方有分割线（key 挂在 message 上）
    expect(find.byKey(const ValueKey('msg_divider_s2')), findsOneWidget);
    expect(find.byKey(const ValueKey('msg_divider_s1')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('表情回应：添加 reaction 后气泡角落出现角标（本地闭环）', (tester) async {
    final msg =
        makeMessage().copyWith(msgId: 's1', status: MessageStatus.serverReceived);
    logic.messages.add(msg);
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pumpAndSettle();
    expect(find.text('👍'), findsNothing);

    logic.addMessageReaction(msg, '👍');
    await tester.pumpAndSettle();

    expect(find.text('👍'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长按 420ms 触发消息操作回调（OkLongPress）', (tester) async {
    ChatMessage? longPressed;
    logic.messages.add(
        makeMessage().copyWith(msgId: 's1', status: MessageStatus.serverReceived));
    await tester.pumpWidget(
        wrapBody(buildListBody(onLongPress: (_, m) => longPressed = m)));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('hi'));
    await tester.pumpAndSettle();

    expect(longPressed?.msgId, 's1');
    expect(tester.takeException(), isNull);
  });
}
