import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 朋友圈卡片（分片 2 照稿）：
/// 圆形头像（--ds-r-pill）、内容 3 行截断、横滑 3 图（--ds-r-8）、
/// 点赞/评论操作栏、白底 + 整宽 hairline 分割、按下态 --ds-bg-press。
class PostCard extends StatelessWidget {
  final Post post;
  final VoidCallback? onLike;
  final VoidCallback? onTap;

  const PostCard({super.key, required this.post, this.onLike, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s16,
            vertical: OkSpacing.s12,
          ),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: OkColors.divider, width: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 用户信息行
              Row(
                children: [
                  OkAvatar(
                    name: post.nickname,
                    imageUrl: post.avatar != null
                        ? ApiConstants.getFullAvatarUrl(post.avatar)
                        : null,
                    size: OkAvatarSize.l,
                  ),
                  const SizedBox(width: OkSpacing.s8),
                  Expanded(
                    child: Text(
                      post.nickname,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: OkColors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    post.createdAt,
                    style: OkTextStyles.caption
                        .copyWith(color: OkColors.textTertiary),
                  ),
                ],
              ),
              const SizedBox(height: OkSpacing.s8),
              // 内容（3 行截断）
              Text(
                post.content,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: OkColors.textPrimary,
                ),
              ),
              // 图片（横滑，最多 3 张）
              if (post.mediaUrls.isNotEmpty) ...[
                const SizedBox(height: OkSpacing.s8),
                SizedBox(
                  height: 80,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount:
                        post.mediaUrls.length > 3 ? 3 : post.mediaUrls.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: OkSpacing.s4),
                    itemBuilder: (_, i) => ClipRRect(
                      borderRadius: BorderRadius.circular(OkRadius.r8),
                      child: Image.network(
                        ApiConstants.getFullAvatarUrl(post.mediaUrls[i]),
                        width: 80,
                        height: 80,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 80,
                          height: 80,
                          color: OkColors.bgChat,
                          child: const Icon(
                            Icons.image,
                            size: 20,
                            color: OkColors.textTertiary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: OkSpacing.s8),
              // 操作栏（点赞/评论）
              Row(
                children: [
                  GestureDetector(
                    onTap: onLike,
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: OkSpacing.s4,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            post.isLiked
                                ? Icons.favorite
                                : Icons.favorite_border,
                            size: 16,
                            color: post.isLiked
                                ? OkColors.danger
                                : OkColors.textTertiary,
                          ),
                          const SizedBox(width: OkSpacing.s4),
                          Text(
                            '${post.likeCount}',
                            style: OkTextStyles.caption,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: OkSpacing.s24),
                  const Icon(
                    Icons.comment,
                    size: 16,
                    color: OkColors.textTertiary,
                  ),
                  const SizedBox(width: OkSpacing.s4),
                  Text(
                    '${post.commentCount}',
                    style: OkTextStyles.caption,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
