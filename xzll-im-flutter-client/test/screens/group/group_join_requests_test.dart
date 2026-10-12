import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_request.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_service.dart';
import 'package:xzll_im_flutter_client/screens/group/group_join_requests/group_join_requests_logic.dart';
import 'package:xzll_im_flutter_client/screens/group/group_join_requests/group_join_requests_view.dart';

/// 可控桩：2 条待审，审批后从列表移除
class _FakePlazaService extends PlazaService {
  final requests = <PlazaJoinRequest>[
    const PlazaJoinRequest(
      requestId: 'r1',
      groupId: 'g1',
      groupName: '深圳 · 徒步群',
      userId: 'u1',
      nickname: '林小风',
      message: '想加入组织',
      status: 0,
      createTime: '2026-08-25 10:00:00',
    ),
    const PlazaJoinRequest(
      requestId: 'r2',
      groupId: 'g1',
      groupName: '深圳 · 徒步群',
      userId: 'u2',
      nickname: '阿航',
      message: '',
      status: 0,
      createTime: '2026-08-25 11:00:00',
    ),
  ];

  bool handleResult = true;
  int pendingCountResult = 1;

  @override
  Future<ApiResponse<List<PlazaJoinRequest>>> joinRequests(String groupId) async {
    return ApiResponse.success(List<PlazaJoinRequest>.of(requests));
  }

  @override
  Future<ApiResponse<void>> handleJoin(String requestId, {required bool approve}) async {
    if (!handleResult) return ApiResponse.error('操作失败');
    requests.removeWhere((r) => r.requestId == requestId);
    return ApiResponse.success(null);
  }

  @override
  Future<ApiResponse<int>> pendingCount() async {
    return ApiResponse.success(pendingCountResult);
  }
}

/// 群主侧加入申请页（审核制）：列表渲染 / 同意入群 / 拒绝 / 空态，无红屏
void main() {
  late _FakePlazaService service;
  late GroupJoinRequestsLogic controller;

  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  /// setUp 阶段 onInit 即拉列表（await 让出后 setUp 已结束），
  /// 为可控时序这里在测试体内手动建控制器再泵页。
  GroupJoinRequestsLogic putController() {
    service = _FakePlazaService();
    controller = GroupJoinRequestsLogic(groupId: 'g1', service: service);
    return Get.put(controller);
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      const GetMaterialApp(
        home: GroupJoinRequestsView(),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('待审列表渲染：头像昵称/留言/时间/双按钮，无红屏', (tester) async {
    putController();
    await pumpPage(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('加入申请'), findsOneWidget);
    expect(find.text('林小风'), findsOneWidget);
    expect(find.textContaining('想加入组织'), findsOneWidget);
    expect(find.text('阿航'), findsOneWidget);
    expect(find.textContaining('2026-08-25 10:00:00'), findsOneWidget);
    expect(find.text('同意'), findsNWidgets(2));
    expect(find.text('拒绝'), findsNWidgets(2));
    // 无留言的申请不渲染「留言：」行
    expect(find.textContaining('留言：'), findsOneWidget);
  });

  testWidgets('点同意：toast 已同意入群 + 列表刷新，无红屏', (tester) async {
    putController();
    await pumpPage(tester);

    await tester.tap(find.text('同意').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.text('已同意入群'), findsOneWidget);
    expect(find.text('林小风'), findsNothing);
    expect(find.text('阿航'), findsOneWidget);
  });

  testWidgets('点拒绝：toast 已拒绝申请 + 列表刷新，无红屏', (tester) async {
    putController();
    await pumpPage(tester);

    await tester.tap(find.text('拒绝').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.text('已拒绝申请'), findsOneWidget);
    expect(find.text('林小风'), findsNothing);
  });

  testWidgets('全部审完 → 空态，无红屏', (tester) async {
    putController();
    await pumpPage(tester);

    // 模拟群主审完最后一条：清桩后重新拉列表
    service.requests.clear();
    await controller.loadRequests();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('暂无加入申请'), findsOneWidget);
  });

  testWidgets('审批失败：snackbar 提示 + 列表不变，无红屏', (tester) async {
    putController();
    service.handleResult = false;
    await pumpPage(tester);

    await tester.tap(find.text('同意').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('操作失败'), findsWidgets);
    expect(find.text('林小风'), findsOneWidget);
    // Get.snackbar 3s 自动关：推进时钟清掉 pending timer 与退场动画，避免 fake_async 漏表
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));
  });
}
