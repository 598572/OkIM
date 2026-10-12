import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_todo_page.dart';

/// 独立待办页 widget 测试：渲染不红屏 + 待完成/已完成分组 + 空态/失败态 +
/// M1-c 四能力（标记完成/忽略/编辑内容/撤销回待办）。
class _StubApi extends AssistantApi {
  _StubApi(this.todos);

  final List<Map<String, dynamic>> todos;
  int listCalls = 0;
  final List<Map<String, String?>> updates = [];

  @override
  Future<List<Map<String, dynamic>>> listTodos({String? status}) async {
    listCalls++;
    return todos;
  }

  @override
  Future<Map<String, dynamic>> updateTodo({
    required String todoId,
    required String action,
    String? item,
  }) async {
    updates.add({'todoId': todoId, 'action': action, 'item': item});
    for (final t in todos) {
      if ((t['todoId'] ?? t['id'] ?? '').toString() == todoId) {
        if (action == 'EDIT') {
          t['item'] = item;
        } else {
          t['status'] = action == 'REOPEN' ? 'OPEN' : action;
        }
      }
    }
    return {};
  }
}

void main() {
  testWidgets('待办分组渲染：待完成在前、已完成折叠展示、期限可见，无红屏',
      (tester) async {
    Get.testMode = true;
    final api = _StubApi([
      {
        'todoId': '1',
        'item': '预订周五的会议室',
        'status': 'OPEN',
        'deadlineMs': 1791392400000, // 2026-10-08 09:00 前后，仅验证格式化展示
      },
      {
        'todoId': '2',
        'item': '把团建照片发群里',
        'status': 'DONE',
      },
    ]);

    await tester.pumpWidget(GetMaterialApp(home: AssistantTodoPage(api: api)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('我的待办（1 条待完成）'), findsOneWidget,
        reason: 'AppBar 常显未完成数（E-UX 待办提醒数量）');
    expect(find.text('待完成（1）'), findsOneWidget);
    expect(find.text('已完成（1）'), findsOneWidget);
    expect(find.text('预订周五的会议室'), findsOneWidget);
    expect(find.textContaining('把团建照片发群里'), findsOneWidget);
    expect(find.textContaining('期限 '), findsOneWidget);
    expect(find.text('待完成'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
    expect(api.listCalls, 1);

    Get.reset();
  });

  testWidgets('空态：无待办时给出从会话提取的引导', (tester) async {
    Get.testMode = true;

    await tester.pumpWidget(
        GetMaterialApp(home: AssistantTodoPage(api: _StubApi([]))));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('暂无待办'), findsOneWidget);
    expect(find.textContaining('从会话提取待办'), findsOneWidget);

    Get.reset();
  });

  testWidgets('失败态：展示重试入口，点击后重新拉取', (tester) async {
    Get.testMode = true;
    final api = _FailingApi();

    await tester.pumpWidget(GetMaterialApp(home: AssistantTodoPage(api: api)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('待办加载失败'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);

    api.fail = false;
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('待办加载失败'), findsNothing);

    Get.reset();
  });

  testWidgets('全局入口按钮：有未完成待办时显示徽标数字', (tester) async {
    Get.testMode = true;
    final api = _StubApi([
      {'todoId': '1', 'item': '任意一条', 'status': 'OPEN'},
      {'todoId': '2', 'item': '已完成条目', 'status': 'DONE'},
    ]);

    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(body: Center(child: AssistantTodoEntryButton(api: api))),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('1'), findsOneWidget, reason: 'OPEN 数为 1，徽标应显示 1');
    expect(api.listCalls, 1);

    Get.reset();
  });

  testWidgets('M1-c：OPEN 行菜单标记完成 → updateTodo(DONE) → 移入已完成分组',
      (tester) async {
    Get.testMode = true;
    final api = _StubApi([
      {'todoId': '1', 'item': '预订周五的会议室', 'status': 'OPEN'},
    ]);

    await tester.pumpWidget(GetMaterialApp(home: AssistantTodoPage(api: api)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('待办操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('标记完成'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(api.updates.single['action'], 'DONE');
    expect(api.updates.single['todoId'], '1');
    expect(find.text('已完成（1）'), findsOneWidget);
    expect(find.text('待完成'), findsNothing, reason: '无 OPEN 行后不再有待完成状态');

    Get.reset();
  });

  testWidgets('M1-c：DONE 行菜单只有撤销回待办，点击后回到待完成', (tester) async {
    Get.testMode = true;
    final api = _StubApi([
      {'todoId': '2', 'item': '把团建照片发群里', 'status': 'DONE'},
    ]);

    await tester.pumpWidget(GetMaterialApp(home: AssistantTodoPage(api: api)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('待办操作').first);
    await tester.pumpAndSettle();
    expect(find.text('撤销回待办'), findsOneWidget);
    expect(find.text('标记完成'), findsNothing,
        reason: '终态行不提供完成/忽略/编辑入口');
    await tester.tap(find.text('撤销回待办'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(api.updates.single['action'], 'REOPEN');
    expect(find.text('待完成（1）'), findsOneWidget);

    Get.reset();
  });

  testWidgets('M1-c：已忽略默认折叠，展开后可见并可撤销回待办', (tester) async {
    Get.testMode = true;
    final api = _StubApi([
      {'todoId': '3', 'item': '过期不做的提醒', 'status': 'CANCELLED'},
    ]);

    await tester.pumpWidget(GetMaterialApp(home: AssistantTodoPage(api: api)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('已忽略（1）'), findsOneWidget);
    expect(find.text('过期不做的提醒'), findsNothing, reason: '已忽略默认收起');

    await tester.tap(find.text('已忽略（1）'));
    await tester.pumpAndSettle();
    expect(find.text('过期不做的提醒'), findsOneWidget);

    await tester.tap(find.byTooltip('待办操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('撤销回待办'));
    await tester.pumpAndSettle();
    expect(api.updates.single['action'], 'REOPEN');
    expect(find.text('待完成（1）'), findsOneWidget);

    Get.reset();
  });

  testWidgets('M1-c：编辑内容弹窗保存新文本 → updateTodo(EDIT)', (tester) async {
    Get.testMode = true;
    final api = _StubApi([
      {'todoId': '1', 'item': '订门票', 'status': 'OPEN'},
    ]);

    await tester.pumpWidget(GetMaterialApp(home: AssistantTodoPage(api: api)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('待办操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑内容'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '改成明晚订门票');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(api.updates.single['action'], 'EDIT');
    expect(api.updates.single['item'], '改成明晚订门票');
    expect(find.text('改成明晚订门票'), findsOneWidget, reason: '刷新后展示新内容');

    Get.reset();
  });
}

class _FailingApi extends AssistantApi {
  bool fail = true;
  final List<Map<String, dynamic>> todos = [
    {'todoId': '1', 'item': '任意一条', 'status': 'OPEN'},
  ];

  @override
  Future<List<Map<String, dynamic>>> listTodos({String? status}) async {
    if (fail) throw AssistantApiException('网络异常');
    return todos;
  }
}
