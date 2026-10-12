import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/call_history/call_history_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 通话记录页（照稿 s-calllog / renderCallLog：cl-row 头像 + 名字 +
/// 呼入/呼出/未接红 + 时长 + 绿色圆形回拨按钮）。
class CallHistoryView extends GetView<CallHistoryController> {
  const CallHistoryView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('通话记录'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Obx(() {
        // PP-079：失败态与空态分开——原先加载失败被渲染成「还没有通话记录」，
        // 用户以为本来就没记录，且页内没有重试入口。
        final OkPageState state;
        if (controller.isLoading.value && controller.callList.isEmpty) {
          state = OkPageState.loading;
        } else if (controller.callList.isEmpty && controller.loadFailed.value) {
          state = OkPageState.failed;
        } else if (controller.callList.isEmpty) {
          state = OkPageState.empty;
        } else {
          state = OkPageState.normal;
        }
        return OkPageStates(
          state: state,
          failedTitle: '通话记录加载失败'.tr,
          failedSubtitle: '网络异常，请检查网络后重试'.tr,
          onRetry: () => controller.loadHistory(refresh: true),
          empty: OkEmptyData(
            title: '还没有通话记录'.tr,
            subtitle: '从聊天页发起你的第一通电话'.tr,
            icon: Icons.phone_outlined,
          ),
          child: RefreshIndicator(
            onRefresh: () => controller.loadHistory(refresh: true),
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollEndNotification &&
                    notification.metrics.pixels >=
                        notification.metrics.maxScrollExtent - 200) {
                  controller.loadHistory();
                }
                return false;
              },
              child: ListView.builder(
                itemCount: controller.callList.length,
                itemBuilder: (context, index) {
                  final session = controller.callList[index];
                  final children = <Widget>[];
                  if (controller.shouldShowDateSeparator(index)) {
                    children.add(
                      _DateHeader(
                        controller.getDateHeaderText(session.createTime),
                      ),
                    );
                  }
                  children.add(
                    _CallTile(
                      controller: controller,
                      session: session,
                      onRedial: () => controller.redial(session),
                    ),
                  );
                  return Column(children: children);
                },
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _DateHeader extends StatelessWidget {
  const _DateHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: OkSpacing.s16,
        vertical: OkSpacing.s12,
      ),
      child: Text(
        text,
        style: OkTextStyles.secondary.copyWith(color: OkColors.textSecondary),
      ),
    );
  }
}

class _CallTile extends StatelessWidget {
  const _CallTile({
    required this.controller,
    required this.session,
    required this.onRedial,
  });

  final CallHistoryController controller;
  final dynamic session;
  final VoidCallback onRedial;

  @override
  Widget build(BuildContext context) {
    final userName = controller.getTargetUserName(session);
    final avatar = controller.getTargetAvatar(session);
    final isMissed = controller.isMissed(session);
    final isOutgoing = controller.isOutgoing(session);
    final isVideo = session.isVideo;
    final statusText = controller.getStatusText(session);
    final timeText = controller.formatTime(session.createTime);
    final metaColor = isMissed ? OkColors.danger : OkColors.textSecondary;

    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: () => controller.navigateToChat(session),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s16,
            vertical: 12,
          ),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: OkColors.divider, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              _avatar(avatar, userName),
              const SizedBox(width: OkSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      userName,
                      style: OkTextStyles.body.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          isOutgoing ? Icons.call_made : Icons.call_received,
                          size: 12,
                          color: metaColor,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '${isOutgoing ? '呼出'.tr : '呼入'.tr} · ${isMissed ? '未接听'.tr : statusText}',
                            style: OkTextStyles.caption.copyWith(
                              color: metaColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: OkSpacing.s8),
              Text(
                timeText.split(' ').last,
                style: OkTextStyles.micro.copyWith(
                  color: OkColors.textTertiary,
                ),
              ),
              const SizedBox(width: OkSpacing.s8),
              // 绿色圆形回拨按钮（照稿 .cl-call：voice|video 图标）
              GestureDetector(
                onTap: onRedial,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    color: OkColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isVideo ? Icons.videocam : Icons.phone,
                    size: 17,
                    color: OkColors.textInverse,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 头像（CH7W-065：OkAvatar 收编——群/单聊统一首字符彩底兜底，取色 avatarColorFor）
  Widget _avatar(String avatarUrl, String userName) {
    return OkAvatar(name: userName, imageUrl: avatarUrl, size: OkAvatarSize.l);
  }
}
