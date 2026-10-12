import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/social/post_like.dart';
import 'package:xzll_im_flutter_client/screens/discover/widgets/ok_mini_avatar.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/moments_logic.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/media/fullscreen_media_viewer.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 动态/帖子详情共享组件（片 3 照稿 s-momdetail / s-postdetail 同构）。
///
/// 对齐 CSS：.md-likes（灰底 r8 点赞墙）、.md-cmts/.cmt-item（灰底圆角评论楼层）、
/// .md-bar（sticky 底部评论栏：输入 + 赞 + 发送）。

/// 点赞墙（.md-likes）：红心 + 头像叠列（≤5 + 超出 +N）+ 名字串 + 「等 N 人觉得很赞」
class DetailLikeWall extends StatelessWidget {
  const DetailLikeWall({
    super.key,
    required this.caption,
    this.likerNames = const [],
    this.likers = const [],
    this.isPostLikeCaption = false,
  });

  /// 名字串（fallback：无 likes 接口时用名字列表，如话题帖）
  final List<String> likerNames;
  /// 真实点赞用户（详情页接 GET /post/likes/{postId}）
  final List<PostLike> likers;
  /// 副文案（等 N 人觉得很赞 / N 人点赞）
  final String caption;
  final bool isPostLikeCaption;

  @override
  Widget build(BuildContext context) {
    final names = (likers.isNotEmpty
            ? [for (final l in likers) l.nickname]
            : likerNames)
        .take(8)
        .toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: OkColors.bgChat,
        borderRadius: BorderRadius.circular(OkRadius.r8),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 2,
        runSpacing: 4,
        children: [
          const Icon(Icons.favorite, size: 12, color: OkColors.danger),
          const SizedBox(width: 4),
          if (likers.isNotEmpty) ...[
            // 微信式头像叠列：≤5 个，超出显示 +N 徽标
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 5 && i < likers.length; i++)
                    // 叠列：除第一个外左移 6px（Container 禁负 margin，
                    // 用 Transform.translate 视觉重叠）
                    Transform.translate(
                      offset: i == 0 ? Offset.zero : const Offset(-6, 0),
                      child: _MiniAvatar(
                        name: likers[i].nickname,
                        imageUrl: likers[i].avatar,
                      ),
                    ),
                  if (likers.length > 5)
                    Transform.translate(
                      offset: const Offset(-6, 0),
                      child: _MoreCountBadge(count: likers.length - 5),
                    ),
                ],
              ),
            ),
          ],
          if (names.isNotEmpty)
            Text(
              names.join('、'),
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: OkColors.primaryDeep,
              ),
            ),
          const SizedBox(width: 4),
          Text(caption, style: const TextStyle(fontSize: 12, color: OkColors.textTertiary)),
        ],
      ),
    );
  }
}

/// 方形叠列小头像（.md-likes .t-av：18px、-6px 叠、surface 描边，小圆角）
class _MiniAvatar extends StatelessWidget {
  const _MiniAvatar({required this.name, this.imageUrl});

  final String name;
  final String? imageUrl;

  @override
  Widget build(BuildContext context) {
    final url = ApiConstants.getFullAvatarUrl(imageUrl);
    return Container(
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        border: Border.fromBorderSide(BorderSide(color: OkColors.surface, width: 1.5)),
      ),
      child: url.isEmpty
          ? OkMiniAvatar(name: name, size: 18, radius: 4)
          : ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.network(
                url,
                width: 18,
                height: 18,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    OkMiniAvatar(name: name, size: 18, radius: 4),
              ),
            ),
    );
  }
}

/// 超出 5 个的「+N」徽标（微信式）
class _MoreCountBadge extends StatelessWidget {
  const _MoreCountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: OkColors.bgPage,
        shape: BoxShape.circle,
        border: Border.fromBorderSide(BorderSide(color: OkColors.surface, width: 1.5)),
      ),
      child: Text(
        '+$count',
        style: const TextStyle(fontSize: 8, color: OkColors.textTertiary),
      ),
    );
  }
}

/// 评论楼层条目（微信式 .cmt-item）：28 圆头像 + 「A 回复 B：内容」（昵称蓝色可点）；
/// 回复行加 2px 竖线 + 浅色缩进背景，「回复」二字用三级色（ch7 辨识度修复）。
class DetailCommentItem extends StatelessWidget {
  const DetailCommentItem({
    super.key,
    required this.user,
    required this.text,
    required this.time,
    this.replyToNickname = '',
    this.avatar,
    this.onReply,
  });

  /// 评论者昵称（A，蓝色）
  final String user;
  /// 回复目标昵称（B，回复模式时非空 → 显示「A 回复 B：内容」）
  final String replyToNickname;
  /// 评论者头像（相对路径，走 getFullAvatarUrl；空则首字母兜底）
  final String? avatar;
  final String text;
  final String time;
  /// 点评论 → 进入回复模式
  final VoidCallback? onReply;

  @override
  Widget build(BuildContext context) {
    final isReply = replyToNickname.isNotEmpty;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OkAvatar(
            name: user,
            size: OkAvatarSize.s,
            imageUrl: (avatar ?? '').isNotEmpty
                ? ApiConstants.getFullAvatarUrl(avatar)
                : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    style: const TextStyle(
                        fontSize: 14, height: 1.5, color: OkColors.textPrimary),
                    children: [
                      TextSpan(
                        text: user,
                        style: const TextStyle(
                            fontWeight: FontWeight.w500, color: OkColors.blue),
                      ),
                      if (isReply) ...[
                        TextSpan(
                            text: ' 回复 '.tr,
                            style: const TextStyle(
                                color: OkColors.textTertiary)),
                        TextSpan(
                          text: replyToNickname,
                          style: const TextStyle(
                              fontWeight: FontWeight.w500,
                              color: OkColors.blue),
                        ),
                      ],
                      TextSpan(text: '：$text'),
                    ],
                  ),
                ),
                const SizedBox(height: 3),
                Text(time,
                    style: const TextStyle(
                        fontSize: 10, color: OkColors.textTertiary)),
              ],
            ),
          ),
        ],
      ),
    );
    if (!isReply) {
      return InkWell(onTap: onReply, child: content);
    }
    return InkWell(
      onTap: onReply,
      child: Container(
        decoration: const BoxDecoration(
          color: OkColors.surface,
          border: Border(
              left: BorderSide(width: 2, color: OkColors.dividerStrong)),
        ),
        child: content,
      ),
    );
  }
}

/// sticky 底部评论栏（.md-bar：输入框 + 赞按钮 + 发送按钮）
class DetailBottomBar extends StatelessWidget {
  const DetailBottomBar({
    super.key,
    required this.controller,
    required this.hint,
    required this.liked,
    required this.onToggleLike,
    required this.onSend,
    this.liking = false,
    this.submitting = false,
    this.replyToNickname = '',
    this.onClearReply,
  });

  final TextEditingController controller;
  final String hint;
  final bool liked;
  final VoidCallback onToggleLike;
  final VoidCallback onSend;
  /// 点赞请求在途（PP-085）
  final bool liking;
  /// 评论提交在途（PP-085）
  final bool submitting;
  /// 回复目标昵称（非空 = 回复态：输入栏上方显示「回复 @昵称 ✕」chip）
  final String replyToNickname;
  final VoidCallback? onClearReply;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        left: OkSpacing.s16,
        right: OkSpacing.s16,
        top: 10,
        bottom: MediaQuery.of(context).padding.bottom + 10,
      ),
      decoration: const BoxDecoration(
        color: OkColors.surface,
        border: Border(top: BorderSide(color: OkColors.divider, width: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 回复目标 chip：点 ✕ 清回复目标，回到发评论
          if (replyToNickname.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                onTap: onClearReply,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: OkColors.bgChat,
                    borderRadius: BorderRadius.circular(OkRadius.r6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '回复 @@nickname'
                            .trParams({'nickname': replyToNickname}),
                        style: const TextStyle(
                            fontSize: 12, color: OkColors.primaryDeep),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.close,
                          size: 14, color: OkColors.textTertiary),
                    ],
                  ),
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: TextField(
                    controller: controller,
                    onSubmitted: (_) => onSend(),
                    style: const TextStyle(
                        fontSize: 14, color: OkColors.textPrimary),
                    decoration: InputDecoration(
                      hintText: hint,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      filled: true,
                      fillColor: OkColors.bgPage,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.r8),
                        borderSide: const BorderSide(
                            color: OkColors.divider, width: 0.5),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.r8),
                        borderSide: const BorderSide(
                            color: OkColors.divider, width: 0.5),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _BarBtn(
                onTap: onToggleLike,
                enabled: !liking,
                backgroundColor: OkColors.primary,
                child: Row(
                  children: [
                    if (liking)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: OkColors.textInverse),
                      )
                    else
                      Icon(
                        liked ? Icons.favorite : Icons.favorite_border,
                        size: 16,
                        color: liked ? OkColors.danger : OkColors.textInverse,
                      ),
                    const SizedBox(width: 2),
                    Text(liked ? '已赞'.tr : '赞'.tr,
                        style: const TextStyle(
                            fontSize: 13, color: OkColors.textInverse)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _BarBtn(
                onTap: onSend,
                enabled: !submitting,
                backgroundColor: OkColors.primary,
                child: Text(submitting ? '发送中'.tr : '发送'.tr,
                    style: const TextStyle(
                        fontSize: 13, color: OkColors.textInverse)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BarBtn extends StatelessWidget {
  const _BarBtn({
    required this.onTap,
    required this.backgroundColor,
    required this.child,
    this.enabled = true,
  });

  final VoidCallback onTap;
  final Color backgroundColor;
  final Widget child;

  /// PP-085：请求在途时置灰 + 不响应点击（连点的另一半——让用户看见「正在处理」）
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.6,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(OkRadius.r6),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(OkRadius.r6),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 图片九宫格（微信规则 §3.3）：
/// 1 张大图（宽 ≤ 屏宽 2/3，高 max 300）/ 2 张 1×2 / 3 张 1×3 / 4-9 张 3 列（8px 间隔）。
/// 点击图片 → 全屏预览（FullscreenMediaViewer）。
class PostImageGrid extends StatelessWidget {
  const PostImageGrid({
    super.key,
    required this.urls,
    this.placeholderLabel,
    this.onImageTap,
  });

  final List<String> urls;
  /// 无真实图片时的话题渐变占位（话题帖语义）
  final String? placeholderLabel;
  /// 自定义点击回调（默认全屏预览）
  final void Function(int index)? onImageTap;

  @override
  Widget build(BuildContext context) {
    if (urls.isEmpty) return const SizedBox.shrink();
    final width = MediaQuery.of(context).size.width - OkSpacing.s16 * 2 - 40 - 10;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: urls.length == 1
          ? _buildSingle(context, width)
          : _buildGrid(context, width),
    );
  }

  /// 单图：宽 ≤ 内容宽 2/3，高 max 300（无原图比例信息，fit cover 裁剪）
  Widget _buildSingle(BuildContext context, double width) {
    final size = momentSingleImageSize(width);
    return _ImageTile(
      url: urls.first,
      width: size.width,
      height: size.height,
      label: placeholderLabel,
      onTap: () => _open(context, 0),
    );
  }

  Widget _buildGrid(BuildContext context, double width) {
    final side = momentGridSide(width, urls.length);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < urls.length; i++)
          _ImageTile(
            url: urls[i],
            width: side,
            height: side,
            label: placeholderLabel,
            onTap: () => _open(context, i),
          ),
      ],
    );
  }

  void _open(BuildContext context, int index) {
    if (onImageTap != null) {
      onImageTap!(index);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => FullscreenMediaViewer(
        mediaUrls: [for (final u in urls) ApiConstants.getFullAvatarUrl(u)],
        initialIndex: index,
      ),
    ));
  }
}

/// 九宫格图片格：网络图 + 加载失败渐变占位
class _ImageTile extends StatelessWidget {
  const _ImageTile({
    required this.url,
    required this.width,
    required this.height,
    this.label,
    required this.onTap,
  });

  final String url;
  final double width;
  final double height;
  final String? label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(OkRadius.r8),
        child: SizedBox(
          width: width,
          height: height,
          child: Image.network(
            ApiConstants.getFullAvatarUrl(url),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    OkColors.bgChat,
                    OkColors.avatarColors[1].withValues(alpha: 0.26),
                  ],
                ),
              ),
              alignment: Alignment.center,
              child: label != null
                  ? Text('#@label 图片'.trParams({'label': label!}),
                      style: const TextStyle(
                          fontSize: 14, color: OkColors.textInverse))
                  : const Icon(Icons.image,
                      size: 22, color: OkColors.textTertiary),
            ),
          ),
        ),
      ),
    );
  }
}

/// 生成点赞墙副文案的便捷封装（供详情页统一调用）
String detailLikeCaption(int likes, {required bool isPost}) =>
    isPost ? postLikeCaption(likes) : likeWallCaption(likes);
