import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/utils/time_utils.dart';
import 'group_notice_logic.dart';

/// 群公告独立展示页（分片 4）。
///
/// 按 ch07-design-system.md：AppBar 默认浅灰底黑字；正文 surface 卡片；
/// 空态走通用配方（灰 glyph 置于浅灰圆底 + 标题 + 副文案）；
/// 编辑入口仅群主/管理员可见（AppBar 右侧图标）。
class GroupNoticeView extends GetView<GroupNoticeLogic> {
  const GroupNoticeView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('群公告'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
        actions: [
          Obx(
            () => controller.canEdit
                ? IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: controller.editNotice,
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
      body: Obx(() {
        final hasNotice = controller.notice.value.isNotEmpty;
        if (!hasNotice) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: const BoxDecoration(
                    color: OkColors.bgPress,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.campaign_outlined,
                    size: 64,
                    color: OkColors.textTertiary,
                  ),
                ),
                const SizedBox(height: OkSpacing.s16),
                Text('暂无公告'.tr, style: OkTextStyles.title),
                const SizedBox(height: OkSpacing.s8),
                Text('群主或管理员还没有发布公告'.tr, style: OkTextStyles.secondary),
              ],
            ),
          );
        }

        return ListView(
          children: [
            Container(
              color: OkColors.surface,
              padding: const EdgeInsets.all(OkSpacing.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('群公告'.tr, style: OkTextStyles.title),
                  const SizedBox(height: OkSpacing.s8),
                  Text(controller.notice.value, style: OkTextStyles.body),
                  if (controller.noticeTime.value != null) ...[
                    const SizedBox(height: OkSpacing.s12),
                    Text(
                      '更新于 @x'.trParams({'x': TimeUtils.formatDateTime(controller.noticeTime.value!)}),
                      style: const TextStyle(
                        fontSize: 12,
                        color: OkColors.textTertiary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}
