import 'package:flutter_app_badger/flutter_app_badger.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

/// App图标Badge（角标未读数）服务
///
/// 管理App图标上的未读消息角标数字
/// 需要在main.dart中注册到Get依赖注入
class BadgeService extends GetxService {
  static BadgeService get to => Get.find<BadgeService>();

  /// 当前Badge数量
  final _count = 0.obs;
  int get count => _count.value;

  @override
  void onInit() {
    super.onInit();
    info('[BadgeService] 初始化');
  }

  /// 刷新Badge：查询所有会话未读总数，更新角标
  ///
  /// 在以下时机调用：
  /// - IM连接成功后
  /// - 收到新消息时
  /// - 用户退出聊天页面时
  /// - 用户标记已读时
  Future<void> refreshBadge() async {
    try {
      // 从IMSDKManager获取所有会话
      final conversations = await IMSDKManager.to.getConversations();

      // 计算总未读数
      int totalUnread = 0;
      for (final conv in conversations) {
        totalUnread += (conv['unreadCount'] as int?) ?? 0;
      }

      _count.value = totalUnread;
      info('[BadgeService] 刷新Badge: 总未读数=$totalUnread');

      // 更新App图标角标
      await updateBadgeCount(totalUnread);
    } catch (e, s) {
      error('[BadgeService] 刷新Badge失败: $e', s);
    }
  }

  /// 增量更新Badge（+1）
  ///
  /// 当收到新消息且无法立即刷新全部会话时使用
  Future<void> incrementBadge() async {
    try {
      _count.value = _count.value + 1;
      info('[BadgeService] Badge+1: 当前=${_count.value}');
      await updateBadgeCount(_count.value);
    } catch (e, s) {
      error('[BadgeService] 增量Badge失败: $e', s);
    }
  }

  /// 清零Badge
  ///
  /// 在所有消息都已读时调用
  Future<void> clearBadge() async {
    try {
      _count.value = 0;
      info('[BadgeService] Badge已清零');
      await updateBadgeCount(0);
    } catch (e, s) {
      error('[BadgeService] 清零Badge失败: $e', s);
    }
  }

  /// 更新App图标角标数字
  Future<void> updateBadgeCount(int count) async {
    try {
      // 检查设备是否支持Badge
      final bool isSupported = await FlutterAppBadger.isAppBadgeSupported();
      if (!isSupported) {
        info('[BadgeService] 设备不支持App Badge');
        return;
      }

      if (count <= 0) {
        await FlutterAppBadger.removeBadge();
        info('[BadgeService] 已移除Badge');
      } else {
        await FlutterAppBadger.updateBadgeCount(count);
        info('[BadgeService] 已更新Badge: $count');
      }
    } catch (e, s) {
      error('[BadgeService] 更新BadgeCount失败: $e', s);
    }
  }

  @override
  void onClose() {
    info('[BadgeService] 服务关闭');
    super.onClose();
  }
}
