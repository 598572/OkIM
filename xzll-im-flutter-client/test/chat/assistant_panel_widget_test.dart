import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_logic.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_view.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';

/// 助手面板 widget 测试：渲染不红屏（tester.takeException 钉死）+ 关键状态可见。
class _StubApi extends AssistantApi {
  /// F04：回源返回的 resultRaw（问答 answer 结构），默认 null
  Map<String, dynamic>? fallbackResult;

  /// E-UX：历史任务列表（面板打开回填），默认空
  List<Map<String, dynamic>> historyItems = [];
  int historyCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> listHistory({String? chatId, int limit = 30}) async {
    historyCalls++;
    return historyItems;
  }

  @override
  Future<List<Map<String, dynamic>>> listTodos({String? status}) async {
    return const [];
  }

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
    return AssistantTaskInfo(
        taskId: 't-1', status: 'ACCEPTED', resultRaw: fallbackResult);
  }

  @override
  Future<AssistantTaskInfo> getTask(String taskId) async {
    return AssistantTaskInfo(
        taskId: 't-1', status: 'SUCCEEDED', resultRaw: fallbackResult);
  }

  @override
  Future<AssistantTaskInfo> cancelTask(String taskId) async {
    return const AssistantTaskInfo(taskId: 't-1', status: 'CANCELLED');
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
  testWidgets('面板初始态渲染：范围档位与开始按钮可见，无红屏', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('消息助手'), findsOneWidget);
    expect(find.text('开始总结'), findsOneWidget);
    expect(find.text('结果仅本人可见，不会发送到会话'), findsOneWidget);
    expect(find.text('近1小时'), findsOneWidget);
    expect(find.text('近7天'), findsOneWidget);

    Get.reset();
  });

  testWidgets('流式阶段：按钮收起、增量文本与取消入口可见', (tester) async {
    Get.testMode = true;
    final sse = _StubSse();
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: sse,
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pump();

    await logic.startSummary();
    await tester.pump();
    sse.controller.add(AssistantEvent.parse(
        'text_delta', '{"delta":"正在生成的总结片段","generation":1,"seq":1}'));
    // 流式阶段有常驻动画（进度圈），不能用 pumpAndSettle（永不停）
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('正在生成的总结片段'), findsOneWidget);
    expect(find.text('开始总结'), findsNothing,
        reason: '执行中不得重复发起总结');

    Get.reset();
  });

  testWidgets('完成态：展示总结与依据条数', (tester) async {
    Get.testMode = true;
    final sse = _StubSse();
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: sse,
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pump();

    await logic.startSummary();
    await tester.pump();
    sse.controller.add(AssistantEvent.parse('result',
        '{"seq":9,"generation":1,"result":{"summary":"最终总结内容","empty":false,'
        '"inputs":{"text_count":12,"non_text_count":1}}}'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.text('总结完成'), findsOneWidget);
    expect(find.text('最终总结内容'), findsOneWidget);
    expect(find.textContaining('依据 12 条消息'), findsOneWidget);
    expect(find.textContaining('1 条非文本消息未分析'), findsOneWidget);
    expect(find.text('重新总结'), findsOneWidget);

    Get.reset();
  });

  testWidgets('待办模式：范围档位与提取/刷新入口可见，无红屏', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    logic.switchMode(AssistantMode.todos);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('从会话提取待办候选'), findsOneWidget);
    // 刷新/查看全部已收进图标钮（393dp 三文字钮溢出 12px 真机实锤后的重构）
    expect(find.byTooltip('刷新我的待办'), findsOneWidget);
    expect(find.byTooltip('查看全部待办（独立页）'), findsOneWidget);
    // 待办模式同样展示范围档位（提取按档位取数）
    expect(find.text('近1小时'), findsOneWidget);
    expect(find.text('近7天'), findsOneWidget);

    Get.reset();
  });

  testWidgets('待办空候选：draftsEmptyNote 走设计系统空态', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    logic.switchMode(AssistantMode.todos);
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    logic.draftsEmptyNote.value = true;
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('指定范围内没有可提取的待办'), findsOneWidget);

    Get.reset();
  });

  testWidgets('待办提取失败：错误态可见（不得静默回空闲）', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    logic.switchMode(AssistantMode.todos);
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    logic.phase.value = AssistantPhase.failed;
    logic.errorMessage.value = '模型调用连续 3 次返回空响应';
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('提取失败'), findsOneWidget);
    expect(find.text('模型调用连续 3 次返回空响应'), findsOneWidget);
    expect(find.text('重新提取'), findsOneWidget);

    Get.reset();
  });

  testWidgets('待办候选卡：事项/期限输入与确认按钮渲染，无红屏', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    logic.switchMode(AssistantMode.todos);
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    logic.drafts.assignAll([
      {
        'draft_id': 'd-1',
        'item': '周四前买火车票',
        'deadline': '2026-10-08',
        'evidence_msg_id': '1001',
        'owner_evidence': '小王',
      }
    ]);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('候选（确认后才会保存为待办）'), findsOneWidget);
    expect(find.text('周四前买火车票'), findsOneWidget);
    expect(find.text('2026-10-08'), findsOneWidget);
    expect(find.text('确认保存'), findsOneWidget);
    expect(find.text('回看 · 依据'), findsOneWidget);

    Get.reset();
  });

  testWidgets('问答模式：空态与输入入口渲染，无红屏', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    logic.switchMode(AssistantMode.question);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('询问当前会话里讨论过的内容'), findsOneWidget);
    expect(find.text('回答附带原消息依据，点击依据可回看原文'), findsOneWidget);
    expect(find.text('询问本会话讨论过的内容…'), findsOneWidget);

    Get.reset();
  });

  testWidgets('问答轮次：问题气泡、回答与依据 pill 渲染，无红屏', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    logic.switchMode(AssistantMode.question);
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    final turn = QaTurn('我们定了什么时间爬山？');
    turn.answer.value = '大家约定周六早上八点在地铁站集合。';
    turn.citations.addAll([
      const AssistantCitation(msgId: '2001', msgCreateTime: 1000),
      const AssistantCitation(msgId: '2002', msgCreateTime: 2000),
    ]);
    turn.done.value = true;
    logic.qaTurns.add(turn);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('我们定了什么时间爬山？'), findsOneWidget);
    expect(find.text('大家约定周六早上八点在地铁站集合。'), findsOneWidget);
    expect(find.text('依据 1'), findsOneWidget);
    expect(find.text('依据 2'), findsOneWidget);

    Get.reset();
  });

  testWidgets('超长人话 pill：可收缩省略，不 RenderFlex 右溢出（真机 31px 回归）',
      (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    logic.switchMode(AssistantMode.question);
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    final longLabel = AssistantCitation(
      msgId: '3001',
      msgCreateTime: DateTime(2026, 10, 7, 9).millisecondsSinceEpoch,
      fromNickname: 'xzll测试账号001',
      summary: '效率点赞。最后确认：周六早八点西门地铁站B口集合，人均预算120',
    );
    final turn = QaTurn('团建的预算人均多少钱？保险谁负责买？');
    turn.answer.value = '人均预算 120 元，保险由 001 负责购买。';
    turn.citations.addAll([longLabel, longLabel, longLabel]);
    turn.done.value = true;
    logic.qaTurns.add(turn);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull,
        reason: '长标签 pill 必须在卡片宽内省略，不得溢出报错');
    expect(find.textContaining('10月7日 xzll测试账号001'), findsWidgets);

    Get.reset();
  });

  testWidgets('失败态：走设计系统失败态组件，错误信息与重试可见', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    logic.phase.value = AssistantPhase.failed;
    logic.errorMessage.value = '模型调用连续 3 次返回空响应';
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('任务失败'), findsOneWidget);
    expect(find.text('模型调用连续 3 次返回空响应'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    Get.reset();
  });

  testWidgets('F04：SUCCEEDED 先于 result——回源恢复问答轮次（答案+引用）', (tester) async {
    Get.testMode = true;
    final sse = _StubSse();
    final api = _StubApi()
      ..fallbackResult = {
        'answer': '恢复的回答：周六早八点西门B口集合。',
        'citations': [
          {'msgId': '2001', 'msgCreateTime': 1000}
        ],
        'sufficient': true,
      };
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: api,
      sseClient: sse,
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();
    logic.switchMode(AssistantMode.question);
    await tester.pumpAndSettle();

    await logic.ask('测试追问');
    await tester.pump(); // 创建任务 + 订阅（streaming 态）
    // SUCCEEDED 状态先到、本地无 result/streamedText → 触发回源（getTask）
    sse.controller.add(AssistantEvent.parse(
        'status', '{"status":"SUCCEEDED","generation":1,"seq":1}'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('恢复的回答：周六早八点西门B口集合'), findsOneWidget,
        reason: '回源必须恢复问答答案（而不是只按 SummaryResult 解析丢失）');
    expect(find.text('依据 1'), findsOneWidget, reason: '引用可回看');
    Get.reset();
  });

  testWidgets('E-UX 历史回填：打开面板即见此前问答与总结（带历史分隔与角标）',
      (tester) async {
    Get.testMode = true;
    final ts = DateTime(2026, 10, 7, 9).millisecondsSinceEpoch;
    final api = _StubApi()
      ..historyItems = [
        {
          'taskId': '9001',
          'taskType': 'QUESTION',
          'question': '团建的预算人均多少钱？',
          'status': 'SUCCEEDED',
          'createdAtMs': ts,
          'result': {
            'answer': '人均预算 120 元 [msg:7001]',
            'answer_display': '人均预算 120 元（10月7日 xzll测试账号001）',
            'citations': [
              {'msgId': '7001', 'msgCreateTime': ts,
               'fromNickname': 'xzll测试账号001', 'summary': '人均预算120'},
            ],
            'sufficient': true,
          },
        },
        {
          'taskId': '9002',
          'taskType': 'SUMMARY',
          'status': 'SUCCEEDED',
          'createdAtMs': ts,
          'result': {'summary': '已确认事项：\n- 周六早八点集合', 'empty': false},
        },
      ];
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: api,
      sseClient: _StubSse(),
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    // 总结 tab：直接呈现上次总结（历史角标），不再空态
    expect(tester.takeException(), isNull);
    expect(find.text('总结完成'), findsOneWidget);
    expect(find.textContaining('历史总结 · 10月7日'), findsOneWidget);
    expect(find.textContaining('周六早八点集合'), findsOneWidget);
    expect(api.historyCalls, 1, reason: '历史只拉一次');

    // 提问 tab：历史轮次铺出（分隔条+时间小字+人话引用 pill）
    logic.switchMode(AssistantMode.question);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('—— 以下为此前的问答记录 ——'), findsOneWidget);
    expect(find.text('团建的预算人均多少钱？'), findsOneWidget);
    expect(find.textContaining('人均预算 120 元（10月7日'), findsOneWidget);
    expect(find.textContaining('09:00'), findsOneWidget, reason: '历史轮次时间小字');

    Get.reset();
  });

  testWidgets('E-UX：问答列表多轮次时自动滚到底部，新内容免手动下滑', (tester) async {
    Get.testMode = true;
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: _StubApi(),
      sseClient: _StubSse(),
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    logic.switchMode(AssistantMode.question);
    await tester.pumpAndSettle();

    // 添加多轮问答（超出一屏），每轮强制滚到底
    for (int i = 0; i < 8; i++) {
      final turn = QaTurn('问题 $i');
      turn.answer.value = '这是一条足够长的回答内容，用于撑起列表滚动高度，第 $i 轮。';
      turn.done.value = true;
      logic.qaTurns.add(turn);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final c = logic.qaListController;
    expect(c.hasClients, isTrue);
    expect(c.offset, c.position.maxScrollExtent,
        reason: '新轮次加入后列表应自动位于底部（作者反馈：不要手动下滑）');

    Get.reset();
  });

  testWidgets('M1-d 提取历史回看：待办 tab 折叠区展示上次提取候选，默认收起',
      (tester) async {
    Get.testMode = true;
    final ts = DateTime(2026, 10, 6, 15).millisecondsSinceEpoch;
    final api = _StubApi()
      ..historyItems = [
        {
          'taskId': '9100',
          'taskType': 'EXTRACT_TODOS',
          'status': 'SUCCEEDED',
          'createdAtMs': ts,
          'result': {
            'drafts': [
              {
                'draft_id': 'd-1',
                'item': '周五前订会议室',
                'evidence_msg_id': '7001',
                'owner_evidence': '小王',
                'deadline': '周五前',
              },
              {
                'draft_id': 'd-2',
                'item': '把预算表发群里',
                'evidence_msg_id': '7002',
              },
            ],
          },
        },
      ];
    final logic = AssistantPanelLogic(
      chatId: '100-2-9',
      api: api,
      sseClient: _StubSse(),
    );
    logic.onInit();
    Get.put(logic);

    await tester.pumpWidget(const GetMaterialApp(home: AssistantPanelView()));
    await tester.pumpAndSettle();

    logic.switchMode(AssistantMode.todos);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('上次提取'), findsOneWidget);
    expect(find.textContaining('10月6日'), findsOneWidget, reason: '折叠区标题带提取时间');
    expect(find.text('周五前订会议室'), findsNothing, reason: '默认收起不展示候选');

    await tester.tap(find.textContaining('上次提取'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('周五前订会议室'), findsOneWidget);
    expect(find.text('把预算表发群里'), findsOneWidget);
    expect(find.textContaining('回看仅为记录'), findsOneWidget,
        reason: '只读回看不复活确认语义');

    Get.reset();
  });
}
