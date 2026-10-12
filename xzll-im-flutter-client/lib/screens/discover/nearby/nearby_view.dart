import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/social/nearby_user.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_time.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/radar_config.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/radar_widget.dart';
import 'package:xzll_im_flutter_client/screens/discover/widgets/topic_style.dart';
import 'package:xzll_im_flutter_client/screens/greeting/greeting_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 附近的人（片 3 照稿 s-nearby/renderNearby）：
/// 雷达动画头部（148px 圆 + 同心圆 + conic 扫描 2.6s + 3 blip 错峰脉冲 + 中心点）
/// +「正在寻找附近 3 公里内的朋友」+ 性别筛选 chips（全部/男/女）+
/// near-card（圆头像+在线点/名字+距离+「刚刚」/签名/绿「打招呼」按钮）+
/// 点头像→bottom overlay 陌生人资料卡（72 头像/距离/签名/关闭+打招呼）+
/// 打招呼→「已打招呼」disabled（接已有 greeting 接口）。
class NearbyView extends GetView<NearbyController> {
  const NearbyView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('附近的人'.tr, style: OkTextStyles.title),
        centerTitle: true,
        backgroundColor: OkColors.bgPage,
        actions: [
          // 收到的招呼（走查 6 轮逻辑漏修复：greeting 页无入口可达，对方
          // 永远看不到招呼；加入口 + 未处理数红点，点击进 GreetingView）
          Obx(() {
            final count = controller.unhandledGreetings.value;
            return IconButton(
              onPressed: () async {
                await Get.toNamed(RouterName.greeting);
                // 从打招呼页返回后刷新红点（可能已处理）
                controller.loadUnhandledGreetingCount();
              },
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.waving_hand_outlined, size: 22),
                  if (count > 0)
                    Positioned(
                      right: -6,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: OkColors.danger,
                          borderRadius: BorderRadius.circular(OkRadius.pill),
                          border: Border.all(color: OkColors.bgPage, width: 1),
                        ),
                        constraints: const BoxConstraints(minWidth: 14),
                        child: Text(
                          '$count',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 9,
                            height: 1.2,
                            color: OkColors.textInverse,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          }),
          // 重新扫描（照稿 #nearbyRefresh）
          IconButton(
            onPressed: () {
              controller.refresh();
              OkToast.showToast('已重新扫描'.tr);
            },
            icon: const Icon(Icons.refresh, size: 22),
          ),
        ],
      ),
      body: Column(
        children: [
          // 雷达头部（surface 底 + 底部分隔）
          Container(
            width: double.infinity,
            color: OkColors.surface,
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
            child: Column(
              children: [
                const NearbyRadar(),
                const SizedBox(height: 10),
                Obx(
                  () => Text.rich(
                    TextSpan(
                      text: '正在寻找附近 '.tr,
                      children: [
                        TextSpan(
                          text:
                              '${controller.distance.value.toStringAsFixed(0)}${' 公里'.tr}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: OkColors.primaryInk,
                          ),
                        ),
                        TextSpan(text: ' 内的朋友'.tr),
                      ],
                    ),
                    style: const TextStyle(
                      fontSize: 12,
                      color: OkColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 距离档位 chips（1/5/10/50km，默认 10km，切换即重查）
          Obx(() {
            return Container(
              width: double.infinity,
              color: OkColors.bgPage,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  for (final d in nearbyDistanceOptions) ...[
                    FilterChipButton(
                      label: '${d.toStringAsFixed(0)}km',
                      on: controller.distance.value == d,
                      onTap: () => controller.switchDistance(d),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            );
          }),
          // 性别筛选 chips（照稿 .fchip-row）
          Obx(() {
            return Container(
              width: double.infinity,
              color: OkColors.bgPage,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  for (final g in nearbyGenderTabs) ...[
                    FilterChipButton(
                      label: g,
                      on: controller.genderTab.value == g,
                      onTap: () => controller.switchGenderTab(g),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            );
          }),
          Expanded(
            child: Obx(() {
              controller.greeted.length; // 依赖已打招呼状态（按钮翻「已打招呼」）
              if (controller.isLoading.value && controller.users.isEmpty) {
                return const Center(
                  child: CircularProgressIndicator(color: OkColors.primary),
                );
              }
              if (controller.loadFailed.value) {
                return _RetryView(onRetry: controller.refresh);
              }
              final users = controller.displayUsers;
              if (users.isEmpty) {
                // PP-075：筛选无结果 ≠ 附近没人。
                // 服务端 UserProfileExt 不下发 gender，`filterByGender` 恒筛空——
                // 原先复用「附近暂时没有其他用户」+「开启定位」CTA，定位正常时语义也错。
                return _NearbyEmpty(
                  noLocation: controller.noLocation.value,
                  onOpenLocation: controller.openLocation,
                  filterLabel: controller.users.isEmpty
                      ? null
                      : controller.genderTab.value,
                );
              }
              return Container(
                color: OkColors.surface,
                // PP-012：触底加载下一页（controller 早已维护 currentPage/hasMore，
                // 但此前无任何触底监听 → 最多只见首屏 20 人）
                child: NotificationListener<ScrollEndNotification>(
                  onNotification: (notification) {
                    final m = notification.metrics;
                    if (m.pixels >= m.maxScrollExtent - 80) {
                      controller.loadUsers();
                    }
                    return false;
                  },
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: users.length,
                    separatorBuilder: (_, _) => const Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 72,
                      color: OkColors.divider,
                    ),
                    itemBuilder: (_, index) => _NearbyCard(user: users[index]),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _RetryView extends StatelessWidget {
  const _RetryView({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.wifi_off_outlined,
            size: 48,
            color: OkColors.textTertiary,
          ),
          const SizedBox(height: 12),
          Text(
            '加载失败'.tr,
            style: TextStyle(fontSize: 17, color: OkColors.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            '请检查网络设置后重试'.tr,
            style: TextStyle(fontSize: 13, color: OkColors.textSecondary),
          ),
          const SizedBox(height: 16),
          Material(
            color: OkColors.primary,
            borderRadius: BorderRadius.circular(OkRadius.r8),
            child: InkWell(
              onTap: onRetry,
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                alignment: Alignment.center,
                child: Text(
                  '重试'.tr,
                  style: TextStyle(color: OkColors.textInverse),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NearbyEmpty extends StatelessWidget {
  const _NearbyEmpty({
    required this.onOpenLocation,
    this.noLocation = false,
    this.filterLabel,
  });

  final VoidCallback onOpenLocation;

  /// 定位彻底失败（含上次已知位置兜底也无）：文案改为明确引导检查权限
  final bool noLocation;

  /// PP-075：当前生效的筛选（如「男」「女」）。非空且已加载到用户却筛不出人时，
  /// 说明是**筛选条件**导致为空，不是附近没人——此时不显示「开启定位」CTA（定位本是正常的）。
  final String? filterLabel;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.location_on_outlined,
            size: 48,
            color: OkColors.textTertiary,
          ),
          const SizedBox(height: 12),
          Text(
            noLocation
                ? '无法获取定位'.tr
                : (filterLabel != null ? '「$filterLabel」暂时没有用户'.trParams({'filter': filterLabel ?? ''}) : '附近暂时没有其他用户'.tr) ?? '',
            style: const TextStyle(fontSize: 17, color: OkColors.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            noLocation
                ? '请检查定位权限后重试'.tr
                : (filterLabel != null ? '换个筛选条件试试'.tr : '换个距离或过会儿再来看看'.tr),
            style: const TextStyle(fontSize: 13, color: OkColors.textSecondary),
          ),
          if (filterLabel == null) ...[
            const SizedBox(height: 16),
            Material(
              color: OkColors.primary,
              borderRadius: BorderRadius.circular(OkRadius.r8),
              child: InkWell(
                onTap: onOpenLocation,
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  alignment: Alignment.center,
                  child: Text(
                    '开启定位'.tr,
                    style: TextStyle(color: OkColors.textInverse),
                  ),
                ),
              ),
            ),
          ], // 结束 filterLabel == null 的条件集合
        ],
      ),
    );
  }
}

/// near-card（照稿 .near-card）：头像+在线点 / 名字+距离+「刚刚」/ 签名·活跃 / 打招呼
class _NearbyCard extends StatelessWidget {
  const _NearbyCard({required this.user});

  final NearbyUser user;

  Future<void> _greet(BuildContext context) async {
    if (Get.isRegistered<NearbyController>() &&
        Get.find<NearbyController>().greeted.contains(user.userId)) {
      OkToast.showToast('已经打过招呼啦'.tr);
      return;
    }
    final ok = await Get.find<NearbyController>().greet(
      user,
      GreetingController.presetGreetings.first,
    );
    OkToast.showToast(ok ? '已向 @name 打招呼'.trParams({'name': user.nickname}) : '发送失败，请稍后重试'.tr, err: !ok);
  }

  void _openProfile(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: OkColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(OkRadius.r16)),
      ),
      builder: (ctx) {
        final sign = user.sign ?? user.interests ?? '';
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                OkAvatar(
                  name: user.nickname,
                  imageUrl: user.avatar != null
                      ? ApiConstants.getFullAvatarUrl(user.avatar)
                      : null,
                  size: OkAvatarSize.xxl,
                ),
                const SizedBox(height: 10),
                Text.rich(
                  TextSpan(
                    text: user.nickname,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      color: OkColors.textPrimary,
                    ),
                    children: [
                      TextSpan(
                        text: '  ${user.distance.toStringAsFixed(1)}km',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          color: OkColors.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (sign.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    sign,
                    style: const TextStyle(
                      fontSize: 13,
                      color: OkColors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _ProfileBtn(
                        label: '关闭'.tr,
                        primary: false,
                        onTap: () => Navigator.of(ctx).pop(),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ProfileBtn(
                        label: '打招呼'.tr,
                        primary: true,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _greet(ctx);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final nickname = user.nickname;
    final sign = user.sign ?? user.interests;
    final greeted = Get.find<NearbyController>().greeted.contains(user.userId);
    final activeText = relativeActiveTime(user.lastActiveAt, DateTime.now());
    return Container(
      color: OkColors.surface,
      padding: const EdgeInsets.symmetric(
        horizontal: OkSpacing.s16,
        vertical: OkSpacing.s12,
      ),
      child: Row(
        children: [
          // 头像（PP-011：移除恒亮在线绿点）
          // 原型 .avwrap .dot-online 要求在线点，但 NearbyUser 无 online 字段、
          // 服务端也不下发在线状态——原先无条件画绿点会与同一行的「x 小时前活跃」
          // 自相矛盾。宁可不显示，也不呈现假状态；待服务端补字段后再接真值。
          GestureDetector(
            onTap: () => _openProfile(context),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                OkAvatar(
                  name: nickname,
                  imageUrl: user.avatar != null
                      ? ApiConstants.getFullAvatarUrl(user.avatar)
                      : null,
                  size: OkAvatarSize.l,
                ),
              ],
            ),
          ),
          const SizedBox(width: OkSpacing.s12),
          // 主信息（点头像/主区都弹资料卡）
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openProfile(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: OkColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: OkSpacing.s4),
                      Text(
                        '${user.distance.toStringAsFixed(1)}km',
                        style: OkTextStyles.caption.copyWith(
                          color: OkColors.textTertiary,
                        ),
                      ),
                      // 最近活跃时间（服务端 lastActiveAt；「刚刚」只给 <1 分钟前）
                      if (activeText != null) ...[
                        const SizedBox(width: OkSpacing.s4),
                        Text(
                          activeText,
                          style: TextStyle(
                            fontSize: 10,
                            color: OkColors.warningInk,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (sign != null && sign.isNotEmpty) ...[
                    const SizedBox(height: OkSpacing.s4),
                    Text(
                      sign,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: OkTextStyles.caption,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: OkSpacing.s12),
          // 打招呼按钮两态（照稿 .n-act：已打招呼 disabled 灰）
          GestureDetector(
            onTap: greeted ? null : () => _greet(context),
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: greeted ? OkColors.bgChat : OkColors.primary,
                borderRadius: BorderRadius.circular(OkRadius.r6),
              ),
              child: Text(
                greeted ? '已打招呼'.tr : '打招呼'.tr,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: greeted ? OkColors.textTertiary : OkColors.textInverse,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileBtn extends StatelessWidget {
  const _ProfileBtn({
    required this.label,
    required this.primary,
    required this.onTap,
  });

  final String label;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: primary ? OkColors.primary : OkColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(OkRadius.r8),
        side: primary
            ? BorderSide.none
            : const BorderSide(color: OkColors.dividerStrong, width: 0.5),
      ),
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 44,
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: primary ? OkColors.textInverse : OkColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
