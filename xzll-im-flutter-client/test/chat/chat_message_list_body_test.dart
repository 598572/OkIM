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

// IMSDKManager 构造时 eager 实例化真实 SDK，必须用 Mock implements Mock 跳过。
class MockIMSDKManager extends Mock implements IMSDKManager {}

/// fix-client-ui-quality P0-2：根治 chat_view "Tried to build dirty widget in the
/// wrong build scope" 红屏。根因(web 证据)：Obx 依赖注册表与 ListView.builder 的
// lazy Element 生命周期错位。本测试钉契约：消息列表本体（ChatMessageListBody）
// 用 StatefulWidget + ever() 显式监听，build 树内不再用 Obx 包 ListView。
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

  ChatMessageListBody buildListBody() => ChatMessageListBody(
    controller: logic,
    onLongPressMessage: (_, __) {},
    onReplyQuoteTap: (_) {},
    extractImageUrl: (_) => null,
  );

  // 用 serverReceived 状态：sending 状态会渲染 CircularProgressIndicator
  // → pumpAndSettle 永不结束。
  ChatMessage makeSent(String clientMsgId, String msgId) => makeMessage(
    clientMsgId: clientMsgId,
    msgId: msgId,
    status: MessageStatus.serverReceived,
  );

  /// 取 ListView.builder 内部 SliverChildBuilderDelegate.childCount（= itemCount）
  int itemCountOf(WidgetTester tester) {
    final lv = tester.widget<ListView>(find.byType(ListView));
    final delegate = lv.childrenDelegate as SliverChildBuilderDelegate;
    return delegate.childCount ?? 0;
  }

  testWidgets('B: readCount 增量更新后列表稳定（稳定 key 复用、无红屏）', (tester) async {
    for (var i = 0; i < 5; i++) {
      logic.messages.add(makeSent('c$i', 's$i'));
    }
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 模拟已读增量查询结果：仅更新 msgId=s2 的 readCount
    logic.messages[2] = logic.messages[2].copyWith(readCount: 7);
    logic.messages.refresh();
    await tester.pumpAndSettle();

    // 稳定 key 仍全部可找到（element 复用，未整屏重建）；无红屏
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('msg_s:s0')), findsOneWidget);
    expect(find.byKey(const ValueKey('msg_s:s2')), findsOneWidget);
    expect(find.byKey(const ValueKey('msg_s:s4')), findsOneWidget);
  });

  testWidgets('C: 用户上滑后增量合并不强制跳底', (tester) async {
    logic.conversation = groupConversation();
    for (var i = 0; i < 30; i++) {
      logic.messages.add(makeSent('c$i', 's$i'));
    }
    when(() => mockSdk.getLatestMessagesByChatId(any(), limit: any(named: 'limit')))
        .thenAnswer((_) async => List.of(logic.messages));
    when(() => mockSdk.fetchGroupHistory(
          chatId: any(named: 'chatId'),
          lastMsgId: any(named: 'lastMsgId'),
          pageSize: any(named: 'pageSize'),
          reverse: any(named: 'reverse'),
        )).thenAnswer((_) async => []);
    when(() => mockSdk.fetchGroupReadCounts(
          chatId: any(named: 'chatId'),
          fromMsgId: any(named: 'fromMsgId'),
          toMsgId: any(named: 'toMsgId'),
        )).thenAnswer((_) async => []);
    when(() => mockSdk.sendReadReceipt(any(), any(), chatType: any(named: 'chatType')))
        .thenReturn(null);

    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pumpAndSettle();

    // 用户上滑到中部（非底部）
    logic.scrollController.jumpTo(300);
    await tester.pump();
    final offsetBefore = logic.scrollController.offset;
    expect(offsetBefore, greaterThan(0));

    // 增量合并（触发 _scrollToBottomAfterInitialLoad，onlyIfUserAtBottom 生效）
    await logic.initMessagesAndSync();
    await tester.pumpAndSettle();

    // 用户已上滑 → 不强制跳底，视口保持
    expect(logic.scrollController.offset, closeTo(offsetBefore, 1));
    // flush _scrollToBottom 的延迟跳底 Timer（120/320/700ms），避免 pending timer 断言失败
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('A: 连续 add 50 条消息：itemCount 同步增长、不抛异常', (tester) async {
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pump();

    // 初始 0 条
    expect(itemCountOf(tester), 0);

    // 连续 add 50 次（触发 50 次 ever() 回调 → setState）
    for (var i = 0; i < 50; i++) {
      logic.messages.add(makeSent('c$i', 's$i'));
    }
    await tester.pumpAndSettle();

    // itemCount 同步到 50（钉死：messages 变更 → ListView itemCount 同步）
    expect(itemCountOf(tester), 50);
    // 没有红屏异常（wrong build scope 之类的 FlutterError）
    expect(tester.takeException(), isNull);
  });

  testWidgets('B: 设置 highlightedMsgId：对应消息渲染高亮容器', (tester) async {
    logic.messages.addAll([
      makeSent('c0', 's0'),
      makeSent('c1', 's1'),
      makeSent('c2', 's2'),
    ]);

    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pump();

    // 初始无高亮
    expect(find.byKey(const Key('chat_highlight_s1')), findsNothing);

    // 修改 RxString highlightedMsgId → ever() 触发 setState → itemBuilder 重渲染
    logic.highlightedMsgId.value = 's1';
    await tester.pumpAndSettle();

    // 出现高亮容器（钉死：highlightedId 变化 → 对应 item 高亮）
    expect(find.byKey(const Key('chat_highlight_s1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('C: unmount 后再 add：Worker 已解，不抛 setState-after-dispose', (
    tester,
  ) async {
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pump();

    // 卸载组件 → State.dispose() 解 ever() Worker
    await tester.pumpWidget(
      const GetMaterialApp(home: Scaffold(body: SizedBox())),
    );
    await tester.pump();

    // 再 add：Worker 已 dispose，回调不应再触发 setState
    logic.messages.add(makeSent('after', 'after'));
    logic.highlightedMsgId.value = 'after';
    await tester.pumpAndSettle();

    // 钉死：无 setState-after-dispose / 调用已解 Worker 之类异常
    expect(tester.takeException(), isNull);
  });
}
