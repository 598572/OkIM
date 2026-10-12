import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/screens/post/utils/moment_time_formatter.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/detail_sections.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'post_detail_controller.dart';

/// 动态/帖子详情（片 3 照稿 s-momdetail/s-postdetail 同构）：
/// 头部（头像+昵称+时间·来源）→ 正文 → 九宫格 → 点赞墙（灰底 r8 +
/// 头像叠列 + 「等 N 人觉得很赞」）→ 评论楼层（灰底圆角块）→ sticky 底部评论栏。
class PostDetailView extends GetView<PostDetailController> {
  const PostDetailView({super.key});

  /// PP-017：删除确认（与「我的动态」长按删除同一口径）
  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await OkAlert.danger(
      context,
      title: '删除动态'.tr,
      body: '删除后好友将不可见'.tr,
      okLabel: '删除'.tr,
    );
    if (ok != true) return;
    await controller.deletePost();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.surface,
      appBar: AppBar(
        title: Text('详情'.tr, style: OkTextStyles.title),
        centerTitle: true,
        // PP-017：详情页删除入口（仅作者可见）——deletePost 原是死代码，
        // 「我的动态」长按可删、详情页不行
        actions: [
          Obx(() {
            if (!controller.isOwner) return const SizedBox.shrink();
            return IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: '删除'.tr,
              onPressed: () => _confirmDelete(context),
            );
          }),
        ],
      ),
      body: Obx(() {
        if (controller.isLoading.value && controller.post.value == null) {
          return const OkPageStates(
            state: OkPageState.loading,
            child: SizedBox.shrink(),
          );
        }
        final post = controller.post.value;
        if (post == null) {
          return OkPageStates(
            state: OkPageState.empty,
            empty: OkEmptyData(
                icon: Icons.chat_bubble_outline,
                title: '内容不存在或已删除'.tr),
            child: const SizedBox.shrink(),
          );
        }
        final postTime = formatMomentTime(post.createdAt);
        return Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 头部：头像 + 昵称 + 时间 · 来源
                    Row(
                      children: [
                        OkAvatar(
                          name: post.nickname,
                          imageUrl: post.avatar != null
                              ? ApiConstants.getFullAvatarUrl(post.avatar)
                              : null,
                          size: OkAvatarSize.l,
                          square: true,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(post.nickname,
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: OkColors.primaryDeep)),
                              const SizedBox(height: 2),
                              Text(
                                '@time · 动态'.trParams({
                                  'time': postTime.isEmpty ? '刚刚'.tr : postTime
                                }),
                                style: const TextStyle(
                                    fontSize: 11, color: OkColors.textTertiary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (post.content.isNotEmpty)
                      Text(post.content,
                          style: const TextStyle(
                              fontSize: 16,
                              height: 1.7,
                              color: OkColors.textPrimary)),
                    if (post.mediaUrls.isNotEmpty)
                      PostImageGrid(urls: post.mediaUrls),
                    const SizedBox(height: 12),
                    DetailLikeWall(
                      likers: controller.likers,
                      likerNames: controller.likerNames,
                      caption: detailLikeCaption(post.likeCount, isPost: false),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: OkColors.bgChat,
                        borderRadius: BorderRadius.circular(OkRadius.r8),
                      ),
                      child: Column(
                        children: controller.comments.isEmpty
                            ? const [SizedBox.shrink()]
                            : [
                                for (final c in controller.comments)
                                  DetailCommentItem(
                                    user: c.nickname,
                                    avatar: c.avatar,
                                    text: c.content,
                                    time: c.createdAt.isEmpty
                                        ? '刚刚'.tr
                                        : formatMomentTime(c.createdAt),
                                    replyToNickname: c.replyToNickname,
                                    onReply: () => controller.setReplyTo(c),
                                  ),
                              ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            DetailBottomBar(
              controller: controller.commentController,
              hint: controller.commentHint,
              liked: post.isLiked,
              liking: controller.isLiking.value,
              submitting: controller.isSubmitting.value,
              onToggleLike: controller.toggleLike,
              onSend: controller.submitComment,
              replyToNickname: controller.replyToNickname.value,
              onClearReply: controller.clearReply,
            ),
          ],
        );
      }),
    );
  }
}
