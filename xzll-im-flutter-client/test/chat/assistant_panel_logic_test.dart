import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_logic.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';

/// 助手面板逻辑测试：状态机、流式拼接、代次重置、重连快照、取消与失败。
class _FakeApi extends AssistantApi {
  _FakeApi();

  int createCalls = 0;
  int cancelCalls = 0;
  bool failCreate = false;
  String failMessage = '无权访问此会话';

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
    createCalls += 1;
    if (failCreate) {
      throw AssistantApiException(failMessage);
    }
    return const AssistantTaskInfo(taskId: 't-1', status: 'ACCEPTED');
  }

  @override
  Future<AssistantTaskInfo> cancelTask(String taskId) async {
    cancelCalls += 1;
    return const AssistantTaskInfo(taskId: 't-1', status: 'CANCELLED');
  }
}

/// 可控的假 SSE 客户端：测试直接向 sink 推事件
class _FakeSseClient implements AssistantSseClient {
  final controller = StreamController<AssistantEvent>();

  @override
  Stream<AssistantEvent> subscribe(String taskId) => controller.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AssistantEvent _delta(String text, {int generation = 1, int seq = 1}) =>
    AssistantEvent.parse('text_delta',
        '{"delta":"$text","generation":$generation,"seq":$seq}');

void main() {
  late _FakeApi api;
  late _FakeSseClient sse;
  late AssistantPanelLogic logic;

  setUp(() {
    Get.testMode = true;
    api = _FakeApi();
    sse = _FakeSseClient();
    logic = AssistantPanelLogic(chatId: '100-2-9', api: api, sseClient: sse);
    Get.put(logic);
  });

  tearDown(() {
    Get.reset();
  });

  test('初始状态：idle + 预设范围', () {
    expect(logic.phase.value, AssistantPhase.idle);
    logic.onInit();
    expect(logic.ranges.length, 4);
    expect(logic.selectedRange.value, 2);
  });

  test('startSummary 创建任务并进入流式阶段', () async {
    logic.onInit();
    final future = logic.startSummary();
    // 等 createTask 完成（微任务调度）
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(logic.phase.value, AssistantPhase.streaming);
    expect(api.createCalls, 1);
    await future;
  });

  test('text_delta 逐步拼接；result 落到完成态', () async {
    logic.onInit();
    final future = logic.startSummary();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    sse.controller.add(_delta('总结：'));
    sse.controller.add(_delta('周六出发', seq: 2));
    await Future<void>.delayed(Duration.zero);
    expect(logic.streamedText.value, '总结：周六出发');
    expect(logic.phase.value, AssistantPhase.streaming);

    sse.controller.add(AssistantEvent.parse('result',
        '{"seq":9,"generation":1,"result":{"summary":"最终总结","empty":false,'
        '"inputs":{"text_count":5,"non_text_count":2}}}'));
    await Future<void>.delayed(Duration.zero);
    expect(logic.phase.value, AssistantPhase.done);
    expect(logic.result.value?.summary, '最终总结');
    expect(logic.result.value?.textCount, 5);
    await future;
  });

  test('generation 变化时重置旧文本（不拼接不同代次的答案）', () async {
    logic.onInit();
    final future = logic.startSummary();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    sse.controller.add(_delta('旧代次文本', generation: 1));
    await Future<void>.delayed(Duration.zero);
    expect(logic.streamedText.value, '旧代次文本');

    sse.controller.add(_delta('新代次文本', generation: 2));
    await Future<void>.delayed(Duration.zero);
    expect(logic.streamedText.value, '新代次文本',
        reason: '新代次必须重置，不得拼成「旧代次文本新代次文本」');
    await future;
  });

  test('snapshot 事件用服务端已保存文本重置展示', () async {
    logic.onInit();
    final future = logic.startSummary();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    sse.controller.add(_delta('本地已有'));
    await Future<void>.delayed(Duration.zero);
    sse.controller.add(AssistantEvent.parse(
        'snapshot', '{"seq":0,"generation":1,"streamText":"服务端快照文本"}'));
    await Future<void>.delayed(Duration.zero);
    expect(logic.streamedText.value, '服务端快照文本');
    await future;
  });

  test('error 事件进入失败态并带出服务端提示', () async {
    logic.onInit();
    final future = logic.startSummary();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    sse.controller.add(AssistantEvent.parse(
        'error', '{"code":"RANGE_TOO_LARGE","message":"范围内消息超过上限"}'));
    await Future<void>.delayed(Duration.zero);
    expect(logic.phase.value, AssistantPhase.failed);
    expect(logic.errorMessage.value, '范围内消息超过上限');
    await future;
  });

  test('创建失败（权限拒绝）显示服务端 msg', () async {
    api.failCreate = true;
    logic.onInit();
    await logic.startSummary();
    expect(logic.phase.value, AssistantPhase.failed);
    expect(logic.errorMessage.value, '无权访问此会话');
  });

  test('取消任务进入取消态', () async {
    logic.onInit();
    final future = logic.startSummary();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    await logic.cancel();
    expect(api.cancelCalls, 1);
    expect(logic.phase.value, AssistantPhase.cancelled);
    await future;
  });

  test('空范围结果：完成态 + 空提示（不是失败）', () async {
    logic.onInit();
    final future = logic.startSummary();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    sse.controller.add(AssistantEvent.parse('result',
        '{"seq":1,"generation":1,"result":{"summary":"指定范围内没有可总结的消息。",'
        '"empty":true,"inputs":{"text_count":0}}}'));
    await Future<void>.delayed(Duration.zero);
    expect(logic.phase.value, AssistantPhase.done);
    expect(logic.result.value?.empty, isTrue);
    await future;
  });

  test('status 终态事件驱动收尾', () async {
    logic.onInit();
    final future = logic.startSummary();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    sse.controller.add(_delta('只有增量没有result事件'));
    sse.controller.add(AssistantEvent.parse('status', '{"seq":9,"status":"SUCCEEDED"}'));
    await Future<void>.delayed(Duration.zero);
    expect(logic.phase.value, AssistantPhase.done);
    expect(logic.result.value?.summary, '只有增量没有result事件');
    await future;
  });
}
