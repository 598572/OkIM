import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'group_create_logic.dart';

/// 创建群聊（照稿 s-newgroup / renderNewGroup）：好友选择列表（圆头像 +
/// 圆形 checkbox 选中绿实心带勾）+ sticky 底栏「发起群聊（N 人）」，
/// 选中 <2 人禁用（opacity .4）；发起走已有建群接口（群名自动生成）。
class GroupCreateView extends GetView<GroupCreateLogic> {
  const GroupCreateView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('创建群聊'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Column(
        children: [
          Material(
            color: OkColors.surface,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                  horizontal: OkSpacing.s16, vertical: 10),
              child: Text('选择至少 2 位好友'.tr,
                  style: OkTextStyles.secondary),
            ),
          ),
          Expanded(
            child: Obx(() {
              if (controller.isLoading.value) {
                return const Center(
                    child: CircularProgressIndicator(color: OkColors.primary));
              }
              if (controller.friendList.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 96,
                        height: 96,
                        decoration: const BoxDecoration(
                            color: OkColors.bgPress, shape: BoxShape.circle),
                        child: const Icon(Icons.people_outline,
                            size: 56, color: OkColors.textTertiary),
                      ),
                      const SizedBox(height: OkSpacing.s16),
                      Text('暂无好友'.tr, style: OkTextStyles.title),
                      const SizedBox(height: OkSpacing.s8),
                      TextButton(
                        onPressed: () => Get.toNamed('/userSearch'),
                        child: Text('去添加好友'.tr),
                      ),
                    ],
                  ),
                );
              }
              return ListView.builder(
                itemCount: controller.friendList.length,
                itemBuilder: (context, index) => _FriendRow(
                  friend: controller.friendList[index],
                  selected: controller.selectedFriendIds
                      .contains(controller.friendList[index].userId),
                  onTap: () => controller.toggleFriendSelection(
                      controller.friendList[index].userId),
                ),
              );
            }),
          ),
          // sticky 底栏
          SafeArea(
            top: false,
            child: Container(
              color: OkColors.surface,
              padding: const EdgeInsets.fromLTRB(
                  OkSpacing.s16, OkSpacing.s12, OkSpacing.s16, OkSpacing.s12),
              child: Obx(() {
                final n = controller.selectedFriendIds.length;
                final enabled = n >= 2 && !controller.isCreating.value;
                return Opacity(
                  opacity: enabled ? 1 : 0.4,
                  child: SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: Material(
                      color: OkColors.primary,
                      borderRadius: BorderRadius.circular(OkRadius.r8),
                      child: InkWell(
                        onTap: enabled ? controller.createGroup : null,
                        borderRadius: BorderRadius.circular(OkRadius.r8),
                        child: Center(
                          child: controller.isCreating.value
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: OkColors.textInverse),
                                )
                              : Text('发起群聊（@x 人）'.trParams({'x': '$n'}),
                                  style: OkTextStyles.title.copyWith(
                                      color: OkColors.textInverse,
                                      fontSize: 16)),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

/// 好友行（照稿 .ng-row：44 圆头像 + 名字 + 右侧 .ng-check 圆形勾选框）
class _FriendRow extends StatelessWidget {
  const _FriendRow({
    required this.friend,
    required this.selected,
    required this.onTap,
  });

  final UserInfo friend;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = friend.userFullName ?? friend.userName;
    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: 11),
          decoration: const BoxDecoration(
            border:
                Border(bottom: BorderSide(color: OkColors.divider, width: 0.5)),
          ),
          child: Row(
            children: [
              // CH7W-065：OkAvatar 收编，取色统一 avatarColorFor
              OkAvatar(
                name: name,
                imageUrl: friend.headImage,
                size: OkAvatarSize.l,
              ),
              const SizedBox(width: OkSpacing.s12),
              Expanded(
                child: Text(name,
                    style: OkTextStyles.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
              // 圆形 checkbox（照稿 .ng-check：22px 圆、选中绿实心带勾）
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? OkColors.primary : Colors.transparent,
                  border: Border.all(
                    color:
                        selected ? OkColors.primary : OkColors.dividerStrong,
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? const Icon(Icons.check, size: 14, color: OkColors.textInverse)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
