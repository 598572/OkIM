import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:xzll_im_flutter_client/widgets/ok_empty_state.dart';
import 'greeting_controller.dart';

/// 打招呼页（分片 2 照稿）：
/// 完整空态（图标+文案+去附近看看引导）+ 白底卡片 + 令牌配色。
class GreetingView extends GetView<GreetingController> {
  const GreetingView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('打招呼'.tr, style: OkTextStyles.title),
        centerTitle: true,
      ),
      body: Obx(() {
        if (controller.isLoading.value && controller.greetings.isEmpty) {
          return const Center(
            child: CircularProgressIndicator(color: OkColors.primary),
          );
        }
        if (controller.greetings.isEmpty) {
          // PP-013：失败与空态分开——原先 catch 静默，加载失败被渲染成
          // 「还没有收到招呼」，用户以为没人打过招呼、也无从重试。
          if (controller.loadFailed.value) {
            return OkEmptyState(
              icon: Icons.wifi_off,
              title: '招呼列表加载失败'.tr,
              subtitle: '网络异常，请检查网络后重试'.tr,
              actionText: '重试'.tr,
              onAction: controller.refresh,
              isError: true,
            );
          }
          return OkEmptyState(
            icon: Icons.waving_hand_outlined,
            title: '还没有收到招呼'.tr,
            subtitle: '去附近的人逛一圈，给新朋友打个招呼吧'.tr,
            actionText: '去附近看看'.tr,
            onAction: () => Get.toNamed(RouterName.nearbyUsers),
          );
        }
        return RefreshIndicator(
          color: OkColors.primary,
          onRefresh: controller.refresh,
          // PP-068：触底加载下一页。控制器早已维护 currentPage/hasMore，
          // 但此前页面无任何触底监听 → 第 21 条起的招呼永远看不到。
          child: NotificationListener<ScrollEndNotification>(
            onNotification: (notification) {
              final m = notification.metrics;
              if (m.pixels >= m.maxScrollExtent - 80) {
                controller.loadGreetings();
              }
              return false;
            },
            child: ListView.separated(
              itemCount: controller.greetings.length,
              separatorBuilder: (_, _) => const Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 68,
                color: OkColors.divider,
              ),
              itemBuilder: (_, index) {
                final g = controller.greetings[index];
                return Container(
                  color: OkColors.surface,
                  padding: const EdgeInsets.symmetric(
                    horizontal: OkSpacing.s16,
                    vertical: OkSpacing.s12,
                  ),
                  child: Row(
                    children: [
                      OkAvatar(
                        name: g.displayName,
                        imageUrl: g.avatar != null
                            ? ApiConstants.getFullAvatarUrl(g.avatar)
                            : null,
                        size: OkAvatarSize.l,
                      ),
                      const SizedBox(width: OkSpacing.s12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              g.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: OkColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: OkSpacing.s4),
                            Text(
                              g.content,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.4,
                                color: OkColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: OkSpacing.s8),
                      if (g.status == 0)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(
                                Icons.check,
                                color: OkColors.success,
                              ),
                              // PP-013：在途时禁用，防连点重复提交。
                              // 走查实锤（回归 297acaeb）：原写法外层闭包返回内层
                              // 闭包但从不调用——点击等于 no-op，对勾/红叉无响应。
                              onPressed: () {
                                if (controller.isSending.value) return;
                                controller.handleGreeting(g, 'accept');
                              },
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.close,
                                color: OkColors.danger,
                              ),
                              onPressed: () {
                                if (controller.isSending.value) return;
                                controller.handleGreeting(g, 'reject');
                              },
                            ),
                          ],
                        )
                      else
                        Text(
                          g.status == 1 ? '已接受'.tr : '已拒绝'.tr,
                          style: TextStyle(
                            fontSize: 12,
                            color: g.status == 1
                                ? OkColors.success
                                : OkColors.textTertiary,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      }),
    );
  }
}
