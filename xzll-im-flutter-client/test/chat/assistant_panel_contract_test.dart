import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_logic.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';

/// round-3 契约回归（源自独立验收 5 项失败测试，转为正式回归）：
/// F04 终态恢复三问 + F01 追问历史携带引用。
///
/// 事件顺序以服务端真实行为为准：result 事件与 SUCCEEDED 状态可能乱序/缺失，
/// 终态时本地未应用结果必须回源任务表，且回源填充原活动轮次。
class _Api extends AssistantApi {
  int gets = 0;
  List<Map<String, dynamic>>? sentHistory;
  Map<String, dynamic> raw = {
    'answer': '恢复答案',
    'citations': [
      {'msgId': '7001'}
    ],
    'sufficient': true,
  };

  @override
  Future<AssistantTaskInfo> createTask(
      {required String clientRequestId,
      required String chatId,
      String? scope,
      String taskType = 'SUMMARY',
      required int rangeStartMs,
      required int rangeEndMs,
      String? question,
      List<Map<String, dynamic>>? history}) async {
    sentHistory = history;
    return const AssistantTaskInfo(taskId: 't1', status: 'ACCEPTED');
  }

  @override
  Future<AssistantTaskInfo> getTask(String taskId) async {
    gets++;
    return AssistantTaskInfo.fromMap({
      'taskId': taskId,
      'status': 'SUCCEEDED',
      'result': raw,
    });
  }
}

class _Sse implements AssistantSseClient {
  final c = StreamController<AssistantEvent>.broadcast();

  @override
  Stream<AssistantEvent> subscribe(String id) => c.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _flush() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Api api;
  late _Sse sse;
  late AssistantPanelLogic logic;

  setUp(() {
    Get.testMode = true;
    api = _Api();
    sse = _Sse();
    logic = AssistantPanelLogic(chatId: '100-2-9', api: api, sseClient: sse);
    logic.onInit();
  });

  tearDown(() async {
    logic.onClose();
    await sse.c.close();
    Get.reset();
  });

  void event(String type, Map<String, dynamic> payload) {
    sse.c.add(AssistantEvent.parse(type, jsonEncode(payload)));
  }

  test('F04：SUCCEEDED 先到且无 result——回源填充原问题轮次（不新增恢复气泡）', () async {
    await logic.ask('问题原文');
    event('status', {'status': 'SUCCEEDED'});
    await _flush();
    expect(logic.qaTurns.length, 1,
        reason: '回源必须填充原活动轮次，不能留下空回答旧轮再新增一条恢复气泡');
    expect(logic.qaTurns.single.question, '问题原文');
    expect(logic.qaTurns.single.answer.value, '恢复答案');
  });

  test('F04：总结完成后新提问——仅收 SUCCEEDED 也必须回源（旧 result 不阻挡）', () async {
    await logic.startSummary();
    event('result', {'result': {'summary': '旧总结'}});
    await _flush();
    await logic.ask('新问题');
    event('status', {'status': 'SUCCEEDED'});
    await _flush();
    expect(api.gets, 1, reason: '问答终态未应用结果时必须回源');
    expect(logic.qaTurns.last.answer.value, '恢复答案');
  });

  test('F04：总结完成后提取待办——仅收 SUCCEEDED 也必须回源候选', () async {
    await logic.startSummary();
    event('result', {'result': {'summary': '旧总结'}});
    await _flush();
    api.raw = {
      'drafts': [
        {'draft_id': 'd1', 'item': '事项', 'evidence_msg_id': '7001'}
      ]
    };
    await logic.extractTodos();
    event('status', {'status': 'SUCCEEDED'});
    await _flush();
    expect(api.gets, 1);
    expect(logic.drafts.length, 1);
  });

  test('F04：最终答案 text_delta 先到 → SUCCEEDED、result 未到——仍须回源恢复引用', () async {
    await logic.ask('集合地点？');
    event('text_delta', {'delta': '恢复答案', 'generation': 1});
    await _flush();
    event('status', {'status': 'SUCCEEDED', 'generation': 1});
    await _flush();
    expect(api.gets, 1, reason: '已有流式文本不等于结果已应用，必须回源拿权威答案与引用');
    expect(logic.qaTurns.last.citations.length, 1, reason: '不因已有文本按总结收尾丢失引用');
  });

  test('F01：成功轮次后的追问必须携带 assistant 历史与引用（实际发送路径）', () async {
    await logic.ask('首问');
    event('result', {'result': api.raw});
    await _flush();
    await logic.ask('追问');
    final history = api.sentHistory;
    expect(history, isNotNull);
    final assistantEntry = history!.lastWhere((m) => m['role'] == 'assistant');
    expect(assistantEntry['citations'], isNotNull,
        reason: '服务端按引用+taskId 核验旧回答，无引用的历史回答会被整条剔除');
    expect(assistantEntry['taskId'], 't1', reason: '服务端按来源任务绑定可信旧回答');
  });
}
