import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_habit.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 可控桩服务：注入打卡页面控制器，避免真实网络
class _FakeCheckinService extends CheckinService {
  _FakeCheckinService({
    this.status,
    this.checkinResult,
    this.checkinError,
    this.friendsCount = 0,
  });

  List<CheckinHabit>? status;
  bool? checkinResult;
  String? checkinError;
  int friendsCount;

  @override
  Future<ApiResponse<List<CheckinHabit>>> getTodayStatus() async {
    if (status == null) {
      return ApiResponse.error('获取打卡状态失败');
    }
    return ApiResponse.success(status!);
  }

  @override
  Future<ApiResponse<void>> doCheckin(String habitKey) async {
    if (checkinResult == true) {
      return ApiResponse.success(null);
    }
    return ApiResponse.error(checkinError ?? '打卡失败，请稍后重试');
  }

  @override
  Future<ApiResponse<int>> getFriendsTodayCount() async {
    return ApiResponse.success(friendsCount);
  }
}

/// 一起打卡控制器与纯函数测试（D3 微信级：无种子，全真接口）
void main() {
  group('习惯图标/专属色映射（纯函数）', () {
    test('早睡 indigo / 健身 warning / 阅读 teal，未知 key 兜底', () {
      expect(habitIcon('sleep'), Icons.nightlight_round);
      expect(habitIcon('fitness'), Icons.fitness_center);
      expect(habitIcon('reading'), Icons.auto_stories);
      expect(habitColor('sleep'), OkColors.indigo);
      expect(habitColor('fitness'), OkColors.warning);
      expect(habitColor('reading'), OkColors.teal);
      // 未知 key 兜底（不抛异常）
      expect(habitIcon('unknown'), isNotNull);
      expect(habitColor('unknown'), isNotNull);
    });
  });

  group('CheckinHabit 解析', () {
    test('fromJson 解析服务端字段', () {
      final habit = CheckinHabit.fromJson({
        'habitKey': 'sleep',
        'habitName': '早睡',
        'todayChecked': true,
        'streakDays': 7,
      });
      expect(habit.habitKey, 'sleep');
      expect(habit.habitName, '早睡');
      expect(habit.todayChecked, isTrue);
      expect(habit.streakDays, 7);
    });
  });

  group('CheckinController', () {
    test('加载服务端状态成功：习惯列表替换 + 好友打卡数', () async {
      final service = _FakeCheckinService(
        status: [
          const CheckinHabit(habitKey: 'sleep', habitName: '早睡', todayChecked: true, streakDays: 5),
          const CheckinHabit(habitKey: 'fitness', habitName: '健身'),
          const CheckinHabit(habitKey: 'reading', habitName: '阅读'),
        ],
        friendsCount: 3,
      );
      final controller = CheckinController(service: service);
      await controller.loadStatus();

      expect(controller.habits.length, 3);
      expect(controller.habits[0].todayChecked, isTrue);
      expect(controller.habits[0].streakDays, 5);
      expect(controller.friendsToday.value, 3);
    });

    test('加载失败：无种子兜底，置 loadFailed 驱动失败态', () async {
      final controller = CheckinController(service: _FakeCheckinService());
      await controller.loadStatus();

      expect(controller.habits, isEmpty);
      expect(controller.loadFailed, isTrue);
    });

    test('打卡成功：状态翻转 + 连续天数 +1', () async {
      final service = _FakeCheckinService(
        status: [const CheckinHabit(habitKey: 'fitness', habitName: '健身', streakDays: 5)],
        checkinResult: true,
      );
      final controller = CheckinController(service: service);
      await controller.loadStatus();

      final result = await controller.checkin('fitness');

      expect(result, CheckinResult.success);
      expect(controller.habits[0].todayChecked, isTrue);
      expect(controller.habits[0].streakDays, 6);
    });

    test('本地已打卡：不调接口直接判重复', () async {
      final service = _FakeCheckinService(
        status: [const CheckinHabit(habitKey: 'sleep', habitName: '早睡', todayChecked: true)],
        checkinResult: true,
      );
      final controller = CheckinController(service: service);
      await controller.loadStatus();

      final result = await controller.checkin('sleep');

      expect(result, CheckinResult.alreadyDone);
      // 已打卡走本地短路，不请求服务端
      expect(controller.habits[0].streakDays, 0);
    });

    test('服务端重复打卡（msg 含「已经」）：判重复', () async {
      final service = _FakeCheckinService(
        status: [const CheckinHabit(habitKey: 'sleep', habitName: '早睡')],
        checkinError: '今天已经打过卡啦',
      );
      final controller = CheckinController(service: service);
      await controller.loadStatus();

      final result = await controller.checkin('sleep');

      expect(result, CheckinResult.alreadyDone);
      expect(controller.habits[0].todayChecked, isFalse); // 服务端拒绝，不改本地
    });

    test('打卡失败（网络异常）：判失败，状态不变', () async {
      final service = _FakeCheckinService(
        status: [const CheckinHabit(habitKey: 'reading', habitName: '阅读')],
        checkinError: '打卡失败，请稍后重试',
      );
      final controller = CheckinController(service: service);
      await controller.loadStatus();

      final result = await controller.checkin('reading');

      expect(result, CheckinResult.failed);
      expect(controller.habits[0].todayChecked, isFalse);
    });
  });
}
