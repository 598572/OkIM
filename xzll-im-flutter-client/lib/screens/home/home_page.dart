import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_view.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_view.dart';
import 'package:xzll_im_flutter_client/screens/discover/discover_view.dart';
import 'package:xzll_im_flutter_client/screens/mine/mine_view.dart';
import 'package:xzll_im_flutter_client/screens/home/home_logic.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 主页 - 微信风格底部导航（消息、通讯录、发现、我）
class HomePage extends GetView<HomeLogic> {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Obx(() {
        return IndexedStack(
          index: controller.currentIndex.value,
          children: const [
            ConversationView(),
            ContactsView(),
            DiscoverView(),
            MineView(),
          ],
        );
      }),
      bottomNavigationBar: Obx(() {
        return BottomNavigationBar(
          type: BottomNavigationBarType.fixed,
          currentIndex: controller.currentIndex.value,
          onTap: controller.changePage,
          selectedItemColor: OkColors.primary, // --ds-primary Tab 选中
          unselectedItemColor: OkColors.tabInactive, // --ds-tab-inactive
          enableFeedback: false,
          elevation: 0,
          backgroundColor: OkColors.surface,
          selectedFontSize: 12,
          unselectedFontSize: 12,
          iconSize: 28,
          mouseCursor: SystemMouseCursors.click,
          items: [
            BottomNavigationBarItem(
              icon: _buildMessageIcon(),
              label: '消息'.tr,
            ),
            BottomNavigationBarItem(
              icon: _buildContactsIcon(),
              label: '通讯录'.tr,
            ),
            BottomNavigationBarItem(
              icon: _buildDiscoverIcon(),
              label: '发现'.tr,
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.person),
              label: '我'.tr,
            ),
          ],
        );
      }),
    );
  }

  /// 消息图标（带未读数角标）
  Widget _buildMessageIcon() {
    return Obx(() {
      final count = controller.totalUnreadCount.value;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.chat_bubble_outline),
          if (count > 0)
            Positioned(
              right: -8,
              top: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                decoration: BoxDecoration(
                  color: OkColors.danger,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
        ],
      );
    });
  }

  /// 通讯录图标（带新的朋友角标）
  Widget _buildContactsIcon() {
    return Obx(() {
      final count = controller.friendTabBadgeCount.value;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.contacts_outlined),
          if (count > 0)
            Positioned(
              right: -8,
              top: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                decoration: BoxDecoration(
                  color: OkColors.danger,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
        ],
      );
    });
  }

  /// 发现图标
  Widget _buildDiscoverIcon() {
    return Obx(() {
      final hasNew = controller.hasDiscoverNew.value;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.explore_outlined),
          if (hasNew)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: OkColors.danger,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      );
    });
  }
}
