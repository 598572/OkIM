import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_friend_today.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_habit.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_service.dart';

/// 打卡结果三态（供 UI 层选择 toast 文案）
enum CheckinResult { success, alreadyDone, failed }

/// 一起打卡控制器（D3 微信级：today/do/friends 全真接口，无种子兜底）
class CheckinController extends GetxController {
  CheckinController({CheckinService? service}) : _service = service ?? CheckinService();

  final CheckinService _service;

  /// 习惯列表：服务端返回即替换；加载中/失败由 isLoading/loadFailed 驱动页面四态
  final RxList<CheckinHabit> habits = <CheckinHabit>[].obs;

  /// 好友今日已打卡人数（真接口 friends/today，替代 mock 好友动态行）
  final RxInt friendsToday = 0.obs;

  /// 好友今日打卡明细（走查 7 轮：看到哪位朋友打卡了）
  final RxList<CheckinFriendToday> friendsTodayDetail =
      <CheckinFriendToday>[].obs;

  final RxBool isLoading = false.obs;
  final RxBool loadFailed = false.obs;

  /// 打卡请求在途（ch7w-028 防抖：提交中禁点，防连点重复请求）
  final RxBool checking = false.obs;

  @override
  void onInit() {
    super.onInit();
    loadStatus();
  }

  /// 加载今日打卡状态 + 好友打卡数；失败且无数据时置 loadFailed（驱动失败态 + 重试）
  Future<void> loadStatus() async {
    isLoading(true);
    loadFailed(false);
    try {
      final result = await _service.getTodayStatus();
      if (result.success && result.data != null) {
        habits.value = List<CheckinHabit>.of(result.data!);
      } else if (habits.isEmpty) {
        loadFailed(true);
      }
      // 好友今日打卡数：失败静默（不阻塞习惯列表）
      final friends = await _service.getFriendsTodayCount();
      if (friends.success && friends.data != null) {
        friendsToday(friends.data!);
      }
      // 打卡明细（走查 7 轮）：失败静默
      final detail = await _service.getFriendsTodayDetail();
      if (detail.success && detail.data != null) {
        friendsTodayDetail.value = List<CheckinFriendToday>.of(detail.data!);
      }
    } finally {
      isLoading(false);
    }
  }

  /// 打卡：本地已打卡/服务端重复 → alreadyDone；成功翻转状态并 +1 天
  Future<CheckinResult> checkin(String habitKey) async {
    final index = habits.indexWhere((h) => h.habitKey == habitKey);
    if (index < 0) {
      return CheckinResult.failed;
    }
    if (habits[index].todayChecked) {
      return CheckinResult.alreadyDone;
    }
    final result = await _service.doCheckin(habitKey);
    if (result.success) {
      habits[index] = habits[index]
          .copyWith(todayChecked: true, streakDays: habits[index].streakDays + 1);
      return CheckinResult.success;
    }
    final msg = result.message ?? '';
    return msg.contains('已经') ? CheckinResult.alreadyDone : CheckinResult.failed;
  }
}
