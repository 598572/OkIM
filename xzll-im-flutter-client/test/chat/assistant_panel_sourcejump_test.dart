import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_logic.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';

/// P1-2 修复验证（独立复核 2026-10-07 反例）：跨会话引用打开目标会话后，
/// 定位意图必须**及时**随路由传递。
///
/// 修复前：`await Get.offAndToNamed(...)` 的 Future 在目标页**退出**才完成，
/// 之后才调用定位——复核 widget 反例显示目标页可见但 jump 调用 0 次。
/// 修复后：复用收藏跳转机制——设置 `conversation.jumpToMsgId` 并切路由，
/// 目标 ChatLogic onInit 在历史就绪后自动消费定位（jumpToMessage 居中+高亮）。
class _StubApi extends AssistantApi {
  @override
  Future<List<Map<String, dynamic>>> listHistory(
      {String? chatId, int limit = 30}) async {
    return [];
  }

  @override
  Future<List<Map<String, dynamic>>> listTodos({String? status}) async {
    return [];
  }
}

class _StubSse implements AssistantSseClient {
  @override
  Stream<AssistantEvent> subscribe(String taskId) => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Conversation _conv(String chatId, String name) => Conversation(
      name: name,
      headImage: '',
      lastMessage: '原文',
      timestamp: '',
      userId: '100',
      unreadCount: 0,
      chatId: chatId,
      chatType: 1,
    );

void main() {
  final targetChatId = '100-1-140626425856-146537663488';

  testWidgets('跨会话引用：切到目标会话路由且 jumpToMsgId 意图已随参传递',
      (tester) async {
    Get.testMode = true;
    Conversation? received;
    final logic = AssistantPanelLogic(chatId: '', api: _StubApi(), sseClient: _StubSse())
      ..testConversationResolver = (chatId) =>
          chatId == targetChatId ? _conv(targetChatId, '账号003') : null;
    Get.put(logic);

    await tester.pumpWidget(GetMaterialApp(
      // 原生 onGenerateRoute：绕开 GetX PageRedirect（测试自定义路由中间件空指针）
      onGenerateRoute: (settings) {
        if (settings.name == RouterName.chat) { // 生产 openCitation 调 RouterName.chat
          received = settings.arguments as Conversation?;
          return MaterialPageRoute(
              builder: (_) => const Scaffold(body: Text('目标会话页')));
        }
        return null;
      },
      home: const Scaffold(body: SizedBox()),
    ));
    await tester.pumpAndSettle();

    // 模拟通用助手页内点击跨会话依据（当前无 ChatLogic，chatId ≠ 当前）
    logic.openCitation('far-old-msg', chatId: targetChatId);
    await tester.pumpAndSettle();

    expect(find.text('目标会话页'), findsOneWidget,
        reason: '已切换到目标会话页（复核反例中此步可过）');
    final routed = received!;
    expect(routed.chatId, targetChatId);
    expect(routed.jumpToMsgId, 'far-old-msg',
        reason: '定位意图随路由参数传递——目标 ChatLogic onInit '
            '在历史就绪后消费（不再等待路由退出才定位）');

    Get.reset();
  });

  testWidgets('引用不带 chatId 且无聊天页：留在当前页不误跳', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(chatId: '', api: _StubApi(), sseClient: _StubSse());
    Get.put(logic);

    await tester.pumpWidget(GetMaterialApp(
      getPages: [
        GetPage(
            name: '/host',
            page: () => const Scaffold(body: SizedBox())),
      ],
      initialRoute: '/host',
    ));
    await tester.pumpAndSettle();

    logic.openCitation('some-msg'); // 无 chatId：无处可去
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(Get.currentRoute, '/host', reason: '无目标会话时不得误跳转');

    Get.reset();
  });
}
