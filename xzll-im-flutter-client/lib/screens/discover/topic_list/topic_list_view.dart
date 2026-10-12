import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/topic.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_list/topic_list_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 话题广场（微信级：删 mock 种子，列表来自真接口 topic/list；
/// 话题卡（头像首字 + 名称 + 描述 + 内容数）→ 真接口话题详情帖子流。
class TopicListView extends GetView<TopicListController> {
  const TopicListView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('话题广场'.tr, style: OkTextStyles.title),
        centerTitle: true,
        backgroundColor: OkColors.bgPage,
      ),
      body: Obx(() {
        if (controller.isLoading.value && controller.topics.isEmpty) {
          return const OkPageStates(
            state: OkPageState.loading,
            child: SizedBox.shrink(),
          );
        }
        if (controller.loadFailed.value && controller.topics.isEmpty) {
          return OkPageStates(
            state: OkPageState.failed,
            failedTitle: '话题加载失败'.tr,
            failedSubtitle: '请检查网络设置后重试'.tr,
            onRetry: controller.load,
            child: const SizedBox.shrink(),
          );
        }
        if (controller.topics.isEmpty) {
          return OkPageStates(
            state: OkPageState.empty,
            empty: OkEmptyData(
              icon: Icons.tag,
              title: '暂无话题'.tr,
              subtitle: '话题广场建设中，敬请期待'.tr,
            ),
            child: const SizedBox.shrink(),
          );
        }
        return Container(
          color: OkColors.surface,
          child: ListView.separated(
            itemCount: controller.topics.length,
            separatorBuilder: (_, _) => const Divider(
                height: 0.5, thickness: 0.5, indent: 16, color: OkColors.divider),
            itemBuilder: (_, index) {
              final topic = controller.topics[index];
              return _TopicCard(
                topic: topic,
                onTap: () => controller.goToDetail(topic),
              );
            },
          ),
        );
      }),
    );
  }
}

/// 话题卡（照稿 .tp-post 头部样式：圆头像 + 名称 + 描述 + 内容数 + chevron）
class _TopicCard extends StatelessWidget {
  const _TopicCard({required this.topic, required this.onTap});

  final Topic topic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s16, vertical: 14),
        color: OkColors.surface,
        child: Row(
          children: [
            OkAvatar(name: topic.name, size: OkAvatarSize.l),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    topic.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: OkColors.textPrimary,
                    ),
                  ),
                  if (topic.description != null &&
                      topic.description!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      topic.description!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12, color: OkColors.textSecondary),
                    ),
                  ],
                  const SizedBox(height: 3),
                  Text(
                    '@count 篇内容'.trParams({'count': '${topic.postCount}'}),
                    style: const TextStyle(
                        fontSize: 11, color: OkColors.textTertiary),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right,
                size: 16, color: OkColors.textTertiary),
          ],
        ),
      ),
    );
  }
}
