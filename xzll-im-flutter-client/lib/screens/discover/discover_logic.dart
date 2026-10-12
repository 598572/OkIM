import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

class DiscoverLogic extends GetxController {
  /// 发现页入口菜单（照稿 docs/design/ch07-okim-prototype.html 发现页）：
  /// 7 入口，已移除 直播/漂流瓶/闪聊/交友。
  /// [DiscoverMenuItem.route] 为 null 表示页面在其他分片实现，点击先 toast 占位。
  final List<DiscoverMenuItem> menuItems = [
    DiscoverMenuItem(
      icon: Icons.image, // 原型 image
      title: '朋友圈',
      color: OkColors.accentTeal, // --ds-teal
      route: RouterName.postList,
    ),
    DiscoverMenuItem(
      icon: Icons.visibility, // 原型 eye
      title: '看一看',
      color: OkColors.accentIndigo, // --ds-indigo
      route: RouterName.kankan,
    ),
    DiscoverMenuItem(
      icon: Icons.tag, // 原型 hashtag
      title: '话题广场',
      color: OkColors.accentBlue, // --ds-blue
      route: RouterName.topicList,
    ),
    DiscoverMenuItem(
      icon: Icons.check_circle, // 原型 check
      title: '一起打卡',
      color: OkColors.success, // --ds-success
      route: RouterName.checkin,
    ),
    DiscoverMenuItem(
      icon: Icons.location_on, // 原型 location
      title: '附近的人',
      color: OkColors.accentBlue, // --ds-blue
      route: RouterName.nearbyUsers,
    ),
    DiscoverMenuItem(
      icon: Icons.groups, // 原型 group
      title: '群广场',
      color: OkColors.accentPurple, // --ds-purple
      route: RouterName.plaza,
    ),
    DiscoverMenuItem(
      icon: Icons.qr_code_scanner, // 原型 scan
      title: '扫一扫',
      color: OkColors.accentBlue, // --ds-blue
      route: RouterName.scan,
    ),
  ];

  void onItemTap(DiscoverMenuItem item) {
    final route = item.route;
    if (route != null) {
      Get.toNamed(route);
      return;
    }
    // 页面未建：toast 占位（设计系统 §2.14 深色 Toast）
    Get.snackbar(
      '敬请期待',
      '「${item.title}」页面建设中',
      backgroundColor: OkColors.toastBg,
      colorText: OkColors.textInverse,
      borderRadius: OkRadius.r12,
      snackPosition: SnackPosition.BOTTOM,
      margin: const EdgeInsets.all(OkSpacing.s16),
      duration: const Duration(seconds: 2),
    );
  }
}

class DiscoverMenuItem {
  final IconData icon;
  final String title;
  final Color color;
  final String? route;

  const DiscoverMenuItem({
    required this.icon,
    required this.title,
    required this.color,
    this.route,
  });
}
