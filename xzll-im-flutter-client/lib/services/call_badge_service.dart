import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/cache_keys.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/call_session.dart';
import 'package:xzll_im_flutter_client/services/call_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/utils/call_history_merge.dart';

/// 通话历史未接红点服务（feat-call-c2c-experience design Q3）
///
/// 数据源（feat-call-group 8.2 扩展为双来源）：
/// 1. REST 通话历史 video_call_session status==3（c2c 为主，群通话只回主叫）；
/// 2. 本地群通话 CALL_MSG（payload 含 groupId）补齐被邀成员的群通话未接——
///    群通话 calleeId=null 不在 REST 返回内，只能从消息侧取。
/// 两来源按 callId 去重合并后统一计数；"未查看" = 通话 createTime 晚于本地 lastViewedTime。
///
/// 手写单例（非 GetxService），避免改 main.dart 注册；UI 通过 Obx 读 missedCount。
class CallBadgeService {
  CallBadgeService._();
  static final CallBadgeService to = CallBadgeService._();

  /// 未接且未查看的通话数量（响应式，供 Obx 消费）
  final RxInt missedCount = 0.obs;

  /// 上次查看通话历史的时间；初始 epoch0 表示从未查看，所有未接都算红点
  DateTime _lastViewedTime = DateTime.fromMillisecondsSinceEpoch(0);

  bool _initialized = false;

  /// 首次加载持久化的 lastViewedTime（refresh/clear 前调，幂等）
  Future<void> _ensureInit() async {
    if (_initialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ms = prefs.getInt(CacheKeys.callLastViewedTimeKey);
      if (ms != null) {
        _lastViewedTime = DateTime.fromMillisecondsSinceEpoch(ms);
      }
    } catch (e, s) {
      error('[CallBadgeService] 读取 lastViewedTime 失败: $e', s);
    }
    _initialized = true;
  }

  /// 刷新未接红点数：REST 通话历史 + 本地群通话 CALL_MSG 合并去重后，
  /// 统计 status==3 且 createTime 晚于上次查看时间。
  ///
  /// 调用时机：会话列表 onInit、通话结束后返回会话页。网络/解析异常静默兜底（红点不阻塞主流程）。
  Future<void> refresh() async {
    await _ensureInit();
    try {
      final list = await CallService.getCallHistory(page: 1, pageSize: 50);
      // 群通话消息来源：被邀成员的群通话未接（REST 查不到），按 callId 去重防主叫侧双计。
      // SDK 未注册（极端时序）时跳过该来源，保住单聊红点不回归。
      var groupSessions = <CallSession>[];
      if (Get.isRegistered<IMSDKManager>()) {
        final groupMsgs = await IMSDKManager.to.getGroupCallMessages();
        groupSessions = groupMsgs
            .map(CallSession.fromGroupCallMessage)
            .whereType<CallSession>()
            .toList();
      }
      final merged = mergeCallHistory(list, groupSessions);
      final count = merged
          .where((s) => s.status == 3 && s.createTime.isAfter(_lastViewedTime))
          .length;
      missedCount.value = count;
      info('[CallBadgeService] 刷新未接红点: $count '
          '(rest=${list.length}, groupMsg=${groupSessions.length}, lastViewed=$_lastViewedTime)');
    } catch (e, s) {
      error('[CallBadgeService] 刷新未接红点失败: $e', s);
    }
  }

  /// 清除红点：进入通话历史页时调用，记录查看时间并持久化。
  Future<void> clear() async {
    await _ensureInit();
    _lastViewedTime = DateTime.now();
    missedCount.value = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        CacheKeys.callLastViewedTimeKey,
        _lastViewedTime.millisecondsSinceEpoch,
      );
      info('[CallBadgeService] 已清除未接红点, lastViewed=$_lastViewedTime');
    } catch (e, s) {
      error('[CallBadgeService] 持久化 lastViewedTime 失败: $e', s);
    }
  }
}
