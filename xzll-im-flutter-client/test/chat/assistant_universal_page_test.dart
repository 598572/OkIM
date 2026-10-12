import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_universal_page.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';

/// M3 通用智能助手页：首页直入跨会话聚合提问（scope=ALL）+ 全局待办，
/// 总结 tab 隐藏（总结锚定单会话），提问提示语为跨会话语义。
class _StubApi extends AssistantApi {
  String? lastScope;
  String? lastChatId;
  String? lastTaskType;
  String? lastQuestion;

  @override
  Future<AssistantTaskInfo> createTask({
    required String clientRequestId,
    required String chatId,
    String? scope,
    String taskType = 'SUMMARY',
    required int rangeStartMs,
    required int rangeEndMs,
    String? question,
    List<Map<String, dynamic>>? history,
  }) async {
    lastScope = scope;
    lastChatId = chatId;
    lastTaskType = taskType;
    lastQuestion = question;
    return const AssistantTaskInfo(taskId: 't-1', status: 'ACCEPTED');
  }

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
  final controller = StreamController<AssistantEvent>.broadcast();

  @override
  Stream<AssistantEvent> subscribe(String taskId) => controller.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('通用页：默认提问 tab、无总结入口；提问按 scope=ALL + chatId 空',
      (tester) async {
    Get.testMode = true;
    final api = _StubApi();

    await tester.pumpWidget(GetMaterialApp(
        home: AssistantUniversalPage(api: api, sseClient: _StubSse())));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('智能助手'), findsOneWidget);
    expect(find.text('提问'), findsOneWidget);
    expect(find.text('待办'), findsOneWidget);
    expect(find.text('总结'), findsNothing, reason: '总结锚定单会话，通用形态隐藏');
    expect(find.text('在我的全部会话中找答案…'), findsOneWidget,
        reason: '提问提示为跨会话语义');

    await tester.enterText(find.byType(TextField), '我最近有哪些安排？');
    await tester.tap(find.byIcon(Icons.send));
    // 提问后进入 streaming 态（转圈动画持续）——不能用 pumpAndSettle（永不 settle），
    // 有限 pump 让 createTask 的 await 链跑完即可
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(api.lastTaskType, 'QUESTION');
    expect(api.lastChatId, '', reason: '通用形态不绑定会话');
    expect(api.lastScope, 'ALL', reason: '跨会话聚合问答（服务端现算授权集合）');
    expect(api.lastQuestion, '我最近有哪些安排？');

    Get.reset();
  });
}
