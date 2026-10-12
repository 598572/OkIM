import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_friend_today.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_habit.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_service.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_view.dart';

/// 可控桩：sleep 已打卡；fitness 打卡成功；reading 打卡报重复；好友今日 5 人打卡
class _FakeCheckinService extends CheckinService {
  @override
  Future<ApiResponse<List<CheckinHabit>>> getTodayStatus() async {
    return ApiResponse.success(const [
      CheckinHabit(habitKey: 'sleep', habitName: '早睡', todayChecked: true, streakDays: 12),
      CheckinHabit(habitKey: 'fitness', habitName: '健身', streakDays: 5),
      CheckinHabit(habitKey: 'reading', habitName: '阅读', streakDays: 8),
    ]);
  }

  @override
  Future<ApiResponse<void>> doCheckin(String habitKey) async {
    if (habitKey == 'fitness') {
      return ApiResponse.success(null);
    }
    return ApiResponse.error('今天已经打过卡啦');
  }

  @override
  Future<ApiResponse<int>> getFriendsTodayCount() async {
    return ApiResponse.success(5);
  }

  @override
  Future<ApiResponse<List<CheckinFriendToday>>> getFriendsTodayDetail() async {
    return ApiResponse.success(const [
      CheckinFriendToday(
        friendId: 'u2',
        friendFullName: '小明同学',
        habitKey: 'sleep',
        habitName: '早睡',
        checkinTime: '2026-08-25T08:00:00',
      ),
      CheckinFriendToday(
        friendId: 'u3',
        friendName: '薄荷凉',
        habitKey: 'fitness',
        habitName: '健身',
        checkinTime: '2026-08-25T09:00:00',
      ),
    ]);
  }
}

/// 一起打卡页面 widget 测试（D3 微信级）：hero 好友打卡数 + 习惯卡片 + 打卡按钮两态 + toast + 无红屏
void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  Future<void> pumpCheckin(WidgetTester tester) async {
    // 控制器必须在 testWidgets 的 FakeAsync 时区内注册：
    // setUp（真实时区）里 onInit 的串行 await 链会被 FakeAsync 泵卡住
    Get.put(CheckinController(service: _FakeCheckinService()));
    await tester.pumpWidget(
      const GetMaterialApp(
        home: CheckinView(),
      ),
    );
    await tester.pump(); // 等 onInit 异步加载完成
    await tester.pump();
    await tester.pump(); // 习惯列表 + 好友数 + 明细三段串行 await
  }

  testWidgets('hero（好友打卡数来自真接口）+ 3 张习惯卡片 + 按钮两态渲染，无红屏', (tester) async {
    await pumpCheckin(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('和朋友互相监督'), findsOneWidget);
    expect(find.text('5 位好友今日已打卡'), findsOneWidget);
    expect(find.text('早睡打卡'), findsOneWidget);
    expect(find.text('健身打卡'), findsOneWidget);
    expect(find.text('阅读打卡'), findsOneWidget);
    expect(find.text('已连续坚持 12 天'), findsOneWidget);
    // sleep 已打卡；fitness/reading 未打卡
    expect(find.text('已打卡'), findsOneWidget);
    expect(find.text('打卡'), findsNWidgets(2));
  });

  testWidgets('打卡成功：按钮翻转为已打卡 + 成功 toast', (tester) async {
    await pumpCheckin(tester);

    await tester.tap(find.text('打卡').first); // 健身卡
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('健身打卡成功，再接再厉'), findsOneWidget);
    expect(find.text('已打卡'), findsNWidgets(2));
  });

  testWidgets('重复打卡：toast 今天已经打过卡啦', (tester) async {
    await pumpCheckin(tester);

    await tester.tap(find.text('已打卡')); // 早睡已打卡按钮
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('今天已经打过卡啦'), findsOneWidget);
  });

  testWidgets('好友打卡明细头像行（走查 7 轮）：昵称·习惯 展示，无红屏', (tester) async {
    await pumpCheckin(tester);

    expect(find.text('小明同学·早睡'), findsOneWidget);
    expect(find.text('薄荷凉·健身'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CH7W-028 打卡防抖：请求未返回时连点只发一次请求，无红屏', (tester) async {
    final gate = Completer<void>();
    final service = _GateCheckinService(gate);
    Get.put(CheckinController(service: service));
    await tester.pumpWidget(
      const GetMaterialApp(
        home: CheckinView(),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(); // 习惯列表 + 好友数 + 明细三段串行 await

    expect(find.text('打卡'), findsNWidgets(2));
    // 快速连点两次（中间不 pump，请求被 gate 挂起）
    await tester.tap(find.text('打卡').first);
    await tester.tap(find.text('打卡').first);
    await tester.pump();

    expect(service.doCheckinCalls, 1); // 防抖生效：只发一次请求
    expect(tester.takeException(), isNull);

    // 放行请求：状态正常翻转，无红屏
    gate.complete();
    await tester.pump();
    await tester.pump();

    expect(service.doCheckinCalls, 1);
    expect(find.textContaining('打卡成功，再接再厉'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// 可控延迟打卡服务：doCheckin 被 [gate] 挂起，用于验证连点防抖
class _GateCheckinService extends CheckinService {
  _GateCheckinService(this.gate);

  final Completer<void> gate;
  int doCheckinCalls = 0;

  @override
  Future<ApiResponse<List<CheckinHabit>>> getTodayStatus() async {
    return ApiResponse.success(const [
      CheckinHabit(habitKey: 'fitness', habitName: '健身', streakDays: 5),
      CheckinHabit(habitKey: 'reading', habitName: '阅读', streakDays: 8),
    ]);
  }

  @override
  Future<ApiResponse<void>> doCheckin(String habitKey) async {
    doCheckinCalls++;
    await gate.future;
    return ApiResponse.success(null);
  }

  @override
  Future<ApiResponse<int>> getFriendsTodayCount() async {
    return ApiResponse.success(0);
  }

  @override
  Future<ApiResponse<List<CheckinFriendToday>>> getFriendsTodayDetail() async {
    return ApiResponse.success(const []);
  }
}
