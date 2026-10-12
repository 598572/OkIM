import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_habit.dart';
import 'package:xzll_im_flutter_client/screens/discover/ok_discover_toast.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 一起打卡（D3 微信级）：hero（好友今日打卡数来自真接口）+ 习惯卡片
/// （图标/专属色/连续天数/打卡按钮两态）
class CheckinView extends GetView<CheckinController> {
  const CheckinView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('一起打卡'.tr), centerTitle: true),
      body: Obx(() {
        if (controller.isLoading.value && controller.habits.isEmpty) {
          return const OkPageStates(
            state: OkPageState.loading,
            child: SizedBox.shrink(),
          );
        }
        if (controller.loadFailed.value && controller.habits.isEmpty) {
          return OkPageStates(
            state: OkPageState.failed,
            failedTitle: '打卡状态加载失败'.tr,
            failedSubtitle: '请检查网络设置后重试'.tr,
            onRetry: controller.loadStatus,
            child: const SizedBox.shrink(),
          );
        }
        if (controller.habits.isEmpty) {
          return OkPageStates(
            state: OkPageState.empty,
            empty: OkEmptyData(
              icon: Icons.check_circle_outline,
              title: '暂无打卡习惯'.tr,
              subtitle: '打卡服务建设中，敬请期待'.tr,
            ),
            child: const SizedBox.shrink(),
          );
        }
        return ListView(
          children: [
            _buildHero(),
            ...controller.habits.map((h) => _HabitCard(
                  habit: h,
                  enabled: !controller.checking.value,
                  onCheckin: () => _handleCheckin(context, h),
                )),
          ],
        );
      }),
    );
  }

  /// hero：对齐设计稿 .ch-hero + 好友今日打卡数（真接口）
  Widget _buildHero() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
      decoration: const BoxDecoration(
        color: OkColors.surface,
        border: Border(bottom: BorderSide(color: OkColors.divider, width: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '和朋友互相监督'.tr,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: OkColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            controller.friendsToday.value > 0
                ? '@count 位好友今日已打卡'
                    .trParams({'count': '${controller.friendsToday.value}'})
                : '每天打卡一点点，坚持看得见'.tr,
            style: const TextStyle(fontSize: 13, color: OkColors.textSecondary),
          ),
          // 好友打卡明细头像行（走查 7 轮：看到哪位朋友打卡了）
          Obx(() {
            final detail = controller.friendsTodayDetail;
            if (detail.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: SizedBox(
                height: 52,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: detail.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, index) {
                    final f = detail[index];
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OkAvatar(
                          name: f.displayName,
                          imageUrl: f.friendAvatar,
                          size: OkAvatarSize.m,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${f.displayName}·${f.habitName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            color: OkColors.textTertiary,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Future<void> _handleCheckin(BuildContext context, CheckinHabit habit) async {
    if (habit.todayChecked) {
      okDiscoverToast(context, '今天已经打过卡啦'.tr);
      return;
    }
    // ch7w-028 防抖：提交中禁点，防连点重复请求（checking 在请求完成前保持 true）
    if (controller.checking.value) return;
    controller.checking(true);
    CheckinResult result;
    try {
      result = await controller.checkin(habit.habitKey);
    } finally {
      controller.checking(false);
    }
    if (!context.mounted) {
      return;
    }
    switch (result) {
      case CheckinResult.success:
        okDiscoverToast(context,
            '@habit打卡成功，再接再厉！'.trParams({'habit': habit.habitName}));
      case CheckinResult.alreadyDone:
        okDiscoverToast(context, '今天已经打过卡啦'.tr);
      case CheckinResult.failed:
        okDiscoverToast(context, '打卡失败，请稍后重试'.tr);
    }
  }
}

/// 习惯卡片：对齐设计稿 .ch-card
class _HabitCard extends StatelessWidget {
  const _HabitCard({
    required this.habit,
    required this.onCheckin,
    this.enabled = true,
  });

  final CheckinHabit habit;
  final VoidCallback onCheckin;

  /// ch7w-028 打卡请求在途时禁点（置灰，配合 controller.checking 防抖）
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final color = habitColor(habit.habitKey);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: const BoxDecoration(
        color: OkColors.surface,
        border: Border(bottom: BorderSide(color: OkColors.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          // 图标 + 专属色（主色 16% 透明底）
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(habitIcon(habit.habitKey), size: 23, color: color),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '@habit打卡'.trParams({'habit': habit.habitName}),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: OkColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '已连续坚持 @days 天'.trParams({'days': '${habit.streakDays}'}),
                  style: const TextStyle(fontSize: 12, color: OkColors.warningInk),
                ),
              ],
            ),
          ),
          // 打卡按钮两态（ch7w-028：请求在途置灰禁点）
          GestureDetector(
            onTap: enabled ? onCheckin : null,
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 15),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: habit.todayChecked
                    ? OkColors.primarySoft
                    : (enabled ? OkColors.primary : OkColors.dividerStrong),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                habit.todayChecked ? '已打卡'.tr : '打卡'.tr,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: habit.todayChecked
                      ? OkColors.primaryDeep
                      : (enabled ? Colors.white : OkColors.textSecondary),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
