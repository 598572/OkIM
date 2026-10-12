import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';

import 'mine_status.dart';

/// 我的页（照稿 s-me / renderMe）：
/// me-card（64 头像/名字/OkIM 号/状态胶囊/二维码）+ 四宫格 me-grid +
/// 装扮中心/设置 cell；三态走 OkPageStates。
class MineView extends StatefulWidget {
  const MineView({super.key});

  @override
  State<MineView> createState() => _MineViewState();
}

class _MineViewState extends State<MineView> {
  MeStatusStore? _store;

  @override
  void initState() {
    super.initState();
    // 单例注入：SP 缓存即时生效 + GET profile/me 服务端覆盖（user-status-sync）
    _store = Get.isRegistered<MeStatusStore>()
        ? Get.find<MeStatusStore>()
        : Get.put(MeStatusStore()..load());
  }

  Future<void> _pickStatus() async {
    final i = await OkSheet.show(
      context,
      title: '我的状态'.tr,
      actions: MeStatusStore.statuses
          .map((s) => OkSheetAction(
                label: s,
                dotColor: MeStatusStore.colorOf(s),
              ))
          .toList(),
    );
    if (i == null) return;
    final s = MeStatusStore.statuses[i];
    // 乐观写本地 + PUT 失败回滚（返回 false 时 UI 已回滚原状态）
    final ok = await _store!.setStatus(s);
    if (!mounted) return;
    OkToast.showToast(
      ok ? '状态已更新为 $s' : '状态更新失败，请重试'.tr,
      showIcon: false,
      err: !ok,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<ProfileController>()) {
      Get.put(ProfileController());
    }
    final controller = Get.find<ProfileController>();

    return Scaffold(
      backgroundColor: OkColors.bgPage,
      body: Obx(() {
        final state = controller.isLoading.value
            ? OkPageState.loading
            : (controller.userInfo.value == null
                ? OkPageState.failed
                : OkPageState.normal);
        return OkPageStates(
          state: state,
          failedTitle: '加载失败'.tr,
          failedSubtitle: '请检查网络设置后重试'.tr,
          onRetry: controller.loadUserProfile,
          child: ListView(
            children: [
              // PP-078：加载失败时给出**可点击重试**的提示条。
              // 原实现 catch 必写兜底 UserInfo → `userInfo.value == null` 恒假
              // → 上面的 failed 分支永远不可达，失败后页内没有任何重试入口。
              // 这里不做整页失败态：「我的」页里的设置/收藏/二维码离线也该能用。
              if (controller.loadFailed.value)
                InkWell(
                  onTap: controller.loadUserProfile,
                  child: Container(
                    color: OkColors.bgPress,
                    padding: const EdgeInsets.symmetric(
                      horizontal: OkSpacing.s16,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline,
                          size: 16,
                          color: OkColors.danger,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '资料加载失败，点击重试'.tr,
                            style: OkTextStyles.caption.copyWith(
                              color: OkColors.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              _MeCard(
                // 加载完成前 userInfo.value 为 null，兜底空对象防红屏（同 me_info_view 防御写法）
                user: controller.testUserInfo ??
                    controller.userInfo.value ??
                    const UserInfo(userId: '', userName: ''),
                displayName: controller.displayUserFullName.value,
                // RxString 在 Obx 内读取：状态变更（含失败回滚）自动刷新胶囊
                status: _store!.status.value,
                onStatusTap: _pickStatus,
              ),
              _MeGrid(
                onFavorites: () => Get.toNamed(RouterName.favoriteList),
                onMoments: () => Get.toNamed(RouterName.postList),
                onStickers: () => Get.toNamed(RouterName.stickers),
                onMyMoments: () =>
                    Get.toNamed(RouterName.postList, arguments: 'mine'),
              ),
              _menuCell(
                icon: Icons.music_note,
                iconBg: OkColors.pinkSoft,
                iconFg: OkColors.pink,
                title: '装扮中心'.tr,
                subtitle: '气泡皮肤 · 聊天背景'.tr,
                onTap: () => Get.toNamed(RouterName.deco),
              ),
              _menuCell(
                icon: Icons.settings_outlined,
                iconBg: OkColors.bgPress,
                iconFg: OkColors.textSecondary,
                title: '设置'.tr,
                onTap: () => Get.toNamed(RouterName.settings),
              ),
              const SizedBox(height: OkSpacing.s24),
            ],
          ),
        );
      }),
    );
  }

  Widget _menuCell({
    required IconData icon,
    required Color iconBg,
    required Color iconFg,
    required String title,
    required VoidCallback onTap,
    String? subtitle,
  }) {
    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: 12),
          decoration: const BoxDecoration(
            border: Border(
                bottom: BorderSide(color: OkColors.divider, width: 0.5)),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(OkRadius.r8),
                ),
                child: Icon(icon, size: 20, color: iconFg),
              ),
              const SizedBox(width: OkSpacing.s12),
              Expanded(
                child: Text(title, style: OkTextStyles.body),
              ),
              if (subtitle != null) ...[
                Text(subtitle, style: OkTextStyles.secondary),
                const SizedBox(width: OkSpacing.s4),
              ],
              const Icon(Icons.chevron_right,
                  size: 16, color: OkColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶部个人信息卡（照稿 .me-card：64 头像 + 名字 + OkIM 号 + 状态胶囊 + 二维码）
class _MeCard extends StatelessWidget {
  const _MeCard({
    required this.user,
    required this.displayName,
    required this.status,
    required this.onStatusTap,
  });

  final UserInfo user;
  final String? displayName;
  final String status;
  final VoidCallback onStatusTap;

  @override
  Widget build(BuildContext context) {
    final name = (displayName?.isNotEmpty == true
            ? displayName
            : user.userFullName ?? user.userName) ??
        '未设置'.tr;
    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: () => Get.toNamed(RouterName.meInfo),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: 22),
          child: Row(
            children: [
              OkAvatar(
                name: name,
                imageUrl: user.headImage,
                size: OkAvatarSize.xxl,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: OkTextStyles.title.copyWith(fontSize: 20)),
                    const SizedBox(height: 3),
                    Text('OkIM 号：${user.userName}',
                        style: OkTextStyles.caption
                            .copyWith(color: OkColors.textSecondary)),
                    const SizedBox(height: 6),
                    // 状态胶囊（照稿 .st-pill：可点 → 六状态选择）
                    GestureDetector(
                      onTap: onStatusTap,
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: OkColors.bgPage,
                          borderRadius: BorderRadius.circular(OkRadius.pill),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: MeStatusStore.colorOf(status),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: OkSpacing.s4),
                            Text(status,
                                style: OkTextStyles.caption.copyWith(
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // 二维码入口（不跟随卡片跳转）
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Get.toNamed(RouterName.myQrcode),
                child: const Padding(
                  padding: EdgeInsets.all(OkSpacing.s8),
                  child: Icon(Icons.qr_code_2,
                      size: 20, color: OkColors.textTertiary),
                ),
              ),
              const Icon(Icons.chevron_right,
                  size: 16, color: OkColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// 四宫格（照稿 .me-grid：微信式实心彩块 44px r11 图标 + 11px 文字）
class _MeGrid extends StatelessWidget {
  const _MeGrid({
    required this.onFavorites,
    required this.onMoments,
    required this.onStickers,
    required this.onMyMoments,
  });

  final VoidCallback onFavorites;
  final VoidCallback onMoments;
  final VoidCallback onStickers;
  final VoidCallback onMyMoments;

  @override
  Widget build(BuildContext context) {
    final items = <(String, IconData, Color, VoidCallback)>[
      ('收藏'.tr, Icons.star, OkColors.gold, onFavorites),
      ('朋友圈'.tr, Icons.image, OkColors.teal, onMoments),
      ('表情'.tr, Icons.emoji_emotions_outlined, OkColors.warning, onStickers),
      ('我的动态'.tr, Icons.auto_awesome, OkColors.purple, onMyMoments),
    ];
    return Container(
      color: OkColors.surface,
      padding: const EdgeInsets.symmetric(
          horizontal: OkSpacing.s16, vertical: 18),
      child: Row(
        children: [
          for (final (i, item) in items.indexed) ...[
            if (i > 0) const SizedBox(width: OkSpacing.s4),
            Expanded(
              child: InkWell(
                onTap: item.$4,
                child: Column(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: item.$3,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(item.$2,
                          size: 22, color: OkColors.textInverse),
                    ),
                    const SizedBox(height: OkSpacing.s8),
                    Text(
                      item.$1,
                      style: OkTextStyles.micro
                          .copyWith(fontSize: 11, color: OkColors.textPrimary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
