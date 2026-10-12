import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/detail_sections.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'topic_detail_controller.dart';

/// 话题详情（片 3 照稿：从占位升级为 s-postdetail 同构帖子流）：
/// 帖子卡（tp-post 样式：头像+昵称+时间/正文可点/九宫格/点赞评论计数），
/// 正文点击 → 服务端帖子详情（RouterName.postDetail）。
class TopicDetailView extends GetView<TopicDetailController> {
  const TopicDetailView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.surface,
      appBar: AppBar(
        title: Obx(() => Text(
              '#${controller.topic.value?.name ?? '话题'.tr}#',
              style: OkTextStyles.title,
            )),
        centerTitle: true,
      ),
      body: Obx(() {
        if (controller.isLoading.value && controller.posts.isEmpty) {
          return const OkPageStates(
            state: OkPageState.loading,
            child: SizedBox.shrink(),
          );
        }
        if (controller.posts.isEmpty) {
          return OkPageStates(
            state: OkPageState.empty,
            empty: OkEmptyData(
              icon: Icons.tag,
              title: '该话题还没有帖子'.tr,
              subtitle: '来发第一条吧'.tr,
            ),
            child: const SizedBox.shrink(),
          );
        }
        return NotificationListener<ScrollNotification>(
          onNotification: (notif) {
            if (notif.metrics.pixels >= notif.metrics.maxScrollExtent - 100) {
              controller.loadMore();
            }
            return false;
          },
          child: ListView.builder(
            itemCount: controller.posts.length,
            itemBuilder: (_, index) {
              final post = controller.posts[index];
              return Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: OkSpacing.s16, vertical: 14),
                decoration: const BoxDecoration(
                  color: OkColors.surface,
                  border: Border(
                      bottom: BorderSide(color: OkColors.divider, width: 0.5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        OkAvatar(
                          name: post.nickname,
                          imageUrl: post.avatar != null
                              ? ApiConstants.getFullAvatarUrl(post.avatar)
                              : null,
                          size: OkAvatarSize.l,
                        ),
                        const SizedBox(width: 11),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(post.nickname,
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: OkColors.textPrimary)),
                            Text(
                              post.createdAt.isEmpty ? '刚刚'.tr : post.createdAt,
                              style: const TextStyle(
                                  fontSize: 11, color: OkColors.textTertiary),
                            ),
                          ],
                        ),
                      ],
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () =>
                          Get.toNamed(RouterName.postDetail, arguments: post.id),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 10),
                          if (post.content.isNotEmpty)
                            Text(post.content,
                                style: const TextStyle(
                                    fontSize: 15,
                                    height: 1.55,
                                    color: OkColors.textPrimary)),
                          if (post.mediaUrls.isNotEmpty)
                            PostImageGrid(urls: post.mediaUrls),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          post.isLiked ? Icons.favorite : Icons.favorite_border,
                          size: 17,
                          color: post.isLiked
                              ? OkColors.pink
                              : OkColors.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        Text('${post.likeCount}',
                            style: const TextStyle(
                                fontSize: 12, color: OkColors.textSecondary)),
                        const SizedBox(width: 26),
                        const Icon(Icons.chat_bubble_outline,
                            size: 17, color: OkColors.textSecondary),
                        const SizedBox(width: 5),
                        Text('${post.commentCount}',
                            style: const TextStyle(
                                fontSize: 12, color: OkColors.textSecondary)),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        );
      }),
    );
  }
}
