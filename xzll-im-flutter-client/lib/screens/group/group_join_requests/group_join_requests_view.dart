import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_request.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'group_join_requests_logic.dart';

/// 群主侧加入申请页（审核制）：待审申请列表（头像昵称/申请留言/时间 + 同意/拒绝）。
/// 操作成功后刷新列表与群信息页 badge；同意后 toast「已同意入群」。
class GroupJoinRequestsView extends GetView<GroupJoinRequestsLogic> {
  const GroupJoinRequestsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('加入申请'.tr),
        centerTitle: true,
      ),
      body: Obx(() {
        if (controller.isLoading.value && controller.requests.isEmpty) {
          return const OkPageStates(
            state: OkPageState.loading,
            child: SizedBox.shrink(),
          );
        }
        if (controller.loadFailed.value && controller.requests.isEmpty) {
          return OkPageStates(
            state: OkPageState.failed,
            failedTitle: '加载失败'.tr,
            failedSubtitle: '请稍后重试'.tr,
            onRetry: controller.loadRequests,
            child: const SizedBox.shrink(),
          );
        }
        if (controller.requests.isEmpty) {
          return OkPageStates(
            state: OkPageState.empty,
            empty: OkEmptyData(
              icon: Icons.mark_email_read_outlined,
              title: '暂无加入申请'.tr,
              subtitle: '有新申请时会出现在这里'.tr,
            ),
            child: const SizedBox.shrink(),
          );
        }
        return RefreshIndicator(
          color: OkColors.primary,
          onRefresh: controller.loadRequests,
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: controller.requests.length,
            separatorBuilder: (_, __) =>
                const Divider(height: 0.5, color: OkColors.divider),
            itemBuilder: (_, i) => _RequestRow(request: controller.requests[i]),
          ),
        );
      }),
    );
  }
}

class _RequestRow extends GetView<GroupJoinRequestsLogic> {
  const _RequestRow({required this.request});

  final PlazaJoinRequest request;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: OkColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          OkAvatar(name: request.nickname, size: OkAvatarSize.l),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  request.nickname.isEmpty ? '申请入群'.tr : request.nickname,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: OkColors.textPrimary,
                  ),
                ),
                if (request.message.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    '留言：@x'.trParams({'x': request.message}),
                    style: const TextStyle(
                        fontSize: 13, color: OkColors.textSecondary),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 2),
                Text(
                  request.createTime,
                  style: const TextStyle(
                      fontSize: 12, color: OkColors.textTertiary),
                ),
              ],
            ),
          ),
          _actionButton(
            label: '拒绝'.tr,
            primary: false,
            onPressed: () => _handle(approve: false),
          ),
          const SizedBox(width: 10),
          _actionButton(
            label: '同意'.tr,
            primary: true,
            onPressed: () => _handle(approve: true),
          ),
        ],
      ),
    );
  }

  Widget _actionButton({
    required String label,
    required bool primary,
    required VoidCallback onPressed,
  }) {
    final disabled = controller.handlingId.value.isNotEmpty;
    return GestureDetector(
      onTap: disabled ? null : onPressed,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: primary
              ? (disabled ? OkColors.primary.withValues(alpha: 0.5) : OkColors.primary)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: primary
              ? null
              : Border.all(color: OkColors.dividerStrong, width: 0.5),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: primary ? OkColors.textInverse : OkColors.textSecondary,
          ),
        ),
      ),
    );
  }

  Future<void> _handle({required bool approve}) async {
    final ok = await controller.handle(request, approve: approve);
    if (!ok) return;
    OkToast.showToast(approve ? '已同意入群'.tr : '已拒绝申请'.tr);
  }
}
