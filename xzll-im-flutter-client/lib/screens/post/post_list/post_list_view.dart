import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/screens/post/utils/moment_time_formatter.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/detail_sections.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/moments_logic.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/post_publish_sheet.dart';
import 'package:xzll_im_flutter_client/screens/post/utils/moments_cover.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_long_press.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'post_list_controller.dart';

/// 朋友圈（微信级 §3）：
/// 渐变 banner + 右上头像名字压边（translateY 26）、右上角半透明发布按钮 →
/// PostPublishSheet 发布（文本 + 图片 ≤9 上传）、动态卡（头像/主色昵称/正文/微信级
/// 九宫格/微信规则时间 + 点赞红心已赞态+评论按钮）、「我的动态」模式长按 480ms
/// 删除 + 撤销 snackbar。
class PostListView extends GetView<PostListController> {
  const PostListView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.surface,
      appBar: AppBar(
        title: Obx(() => Text(
            controller.onlyMine.value ? '我的动态'.tr : '朋友圈'.tr,
            style: OkTextStyles.title)),
        centerTitle: true,
        actions: [
          // 半透明发布按钮（照稿 .mom-pub：34px 圆、text-1 32% 透明底、相机 icon）
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: GestureDetector(
              onTap: _onPublish,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: OkColors.textPrimary.withValues(alpha: 0.32),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.photo_camera_outlined,
                    size: 20, color: OkColors.textInverse),
              ),
            ),
          ),
        ],
      ),
      body: Obx(() {
        final state = controller.isLoading.value && controller.posts.isEmpty
            ? OkPageState.loading
            : controller.loadFailed.value && controller.posts.isEmpty
                ? OkPageState.failed
                : controller.displayPosts.isEmpty
                    ? OkPageState.empty
                    : OkPageState.normal;
        return OkPageStates(
          state: state,
          skeletonRows: 6,
          onRetry: controller.refresh,
          empty: OkEmptyData(
            icon: Icons.image_outlined,
            title: controller.onlyMine.value
                ? '还没有发布过动态'.tr
                : '还没有动态'.tr,
            subtitle: controller.onlyMine.value
                ? '点右上角相机，记录第一条动态'.tr
                : '发布第一条动态，和朋友分享此刻吧'.tr,
            ctaLabel: '发动态'.tr,
            onCta: _onPublish,
          ),
          child: RefreshIndicator(
            color: OkColors.primary,
            onRefresh: controller.refresh,
            child: NotificationListener<ScrollNotification>(
              // 走查9轮：朋友圈没有上拉加载——分页状态齐全但无消费方。
              // 滚到底自动加载下一页（对齐 _CircleList 的加载监听）
              onNotification: (notification) {
                if (notification is ScrollEndNotification &&
                    notification.metrics.pixels >=
                        notification.metrics.maxScrollExtent - 80) {
                  controller.loadPosts();
                }
                return false;
              },
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: controller.displayPosts.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) return const _MomBanner();
                  final i = index - 1;
                  final post = controller.displayPosts[i];
                  return _MomEntry(
                    post: post,
                    onlyMine: controller.onlyMine.value,
                    onTap: () => controller.goToDetail(post.id),
                    onLike: () => controller.likePost(
                        controller.posts.indexOf(post)),
                    onComment: () => controller.goToDetail(post.id),
                    onLongPress: controller.onlyMine.value
                        ? () => _onDelete(context, i)
                        : null,
                  );
                },
              ),
            ),
          ),
        );
      }),
    );
  }

  /// 右上角发布（微信级 §3.1：文本 + 图片选择面板 → 上传 → 发布 → 刷新 + toast）
  Future<void> _onPublish() async {
    final ok = await PostPublishSheet.show(Get.context!);
    if (ok != true) return;
    await controller.refresh();
    OkToast.showToast('已发布'.tr);
  }

  /// 长按删除（ch7w-045 真撤销：确认弹窗 → controller 乐观删除 + snackbar
  /// 「删除中…撤销」→ 失败自动回滚 / 成功留 2 秒撤销窗口，反馈全在 controller）
  Future<void> _onDelete(BuildContext context, int displayIndex) async {
    final ok = await OkAlert.danger(
      context,
      title: '删除动态'.tr,
      body: '删除后好友将不可见'.tr,
      okLabel: '删除'.tr,
    );
    if (ok != true) return;
    final okDelete = await controller.deleteAt(displayIndex);
    // 复核1-P2：防重入——上一条删除未完成时 deleteAt 返回 false，不再静默
    if (!okDelete) OkToast.showToast('正在处理上一条删除，请稍候'.tr, err: true);
  }
}

/// banner 背景（微信级封面交互）：
/// - 自定义封面：长按 banner 或左下小相机 → OkSheet（拍照/相册）→ 选图后
///   先本地 File 直显，上传拿相对 URL 后存 SharedPreferences（本地闭环）
/// - 默认底图：teal→blue→深蓝多 stop 品牌渐变 + 径向光斑 + 底部暗角 scrim
///   （保证右下白字可读），纯 Flutter 无图片资源
/// 名字 + 56 方头像 translateY(26) 压边布局保留。
/// 走查 7 轮：封面不再叠账号头像（用户拍板），纯封面背景。
class _MomBanner extends StatefulWidget {
  const _MomBanner();

  @override
  State<_MomBanner> createState() => _MomBannerState();
}

class _MomBannerState extends State<_MomBanner> {
  MomentsCoverStore? _store;
  /// 本地选图未上传完成前的直显文件（上传成功后清空，改走存储 URL）
  File? _pendingLocal;

  @override
  void initState() {
    super.initState();
    // PP-090：store 是跨登出存活的服务，只在首次 put 时 load 的话，
    // 换账号后 banner 会一直沿用上一个账号留在内存里的封面。
    // load() 内部按账号判重，同账号不会重复打接口。
    _store = Get.isRegistered<MomentsCoverStore>()
        ? Get.find<MomentsCoverStore>()
        : Get.put(MomentsCoverStore());
    _store!.load();
  }

  Future<void> _onChangeCover() async {
    await OkSheet.show(
      context,
      title: '更换相册封面'.tr,
      actions: [
        OkSheetAction(
          label: '拍照'.tr,
          icon: Icons.photo_camera,
          onTap: () => _pickAndUpload(ImageSource.camera),
        ),
        OkSheetAction(
          label: '从手机相册选择'.tr,
          icon: Icons.photo_library_outlined,
          onTap: () => _pickAndUpload(ImageSource.gallery),
        ),
      ],
    );
  }

  Future<void> _pickAndUpload(ImageSource source) async {
    try {
      final picked = await ImagePicker()
          .pickImage(source: source, imageQuality: 85);
      if (picked == null) return;
      // 未上传完成前先本地直显，避免「点了没反应」
      setState(() => _pendingLocal = File(picked.path));
      final resp = await SocialService().uploadImage(File(picked.path));
      final url = resp.data ?? '';
      if (!resp.success || url.isEmpty) {
        setState(() => _pendingLocal = null);
        OkToast.showToast('封面上传失败，请重试'.tr, err: true);
        return;
      }
      final saved = await _store?.setCover(url) ?? false;
      if (!mounted) return;
      setState(() => _pendingLocal = null);
      OkToast.showToast(
          saved ? '封面已更新'.tr : '封面保存失败，请重试'.tr,
          err: !saved);
    } catch (_) {
      // 走查9轮：相册/相机不可用（无权限等）原静默——给用户反馈
      if (mounted) {
        OkToast.showToast('无法使用相机/相册，请检查权限'.tr, err: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 走查 7 轮：封面不叠账号头像，纯封面背景
    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          onLongPress: _onChangeCover,
          child: SizedBox(
            height: 150,
            width: double.infinity,
            child: ClipRect(
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  // 背景层：本地直显 > 自定义封面（存储 URL）> 默认品牌渐变
                  if (_pendingLocal != null)
                    Image.file(
                      _pendingLocal!,
                      width: double.infinity,
                      height: 150,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const _MomDefaultCover(),
                    )
                  else
                    Obx(() {
                      final store = _store;
                      final url = store != null
                          ? coverSource(store.cover.value)
                          : null;
                      if (url == null) return const _MomDefaultCover();
                      return Image.network(
                        url,
                        width: double.infinity,
                        height: 150,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const _MomDefaultCover(),
                      );
                    }),
                  // 封面上的暗角 scrim：无论哪种背景都保证右下白字可读
                  const Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      height: 72,
                      width: double.infinity,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Colors.black38, Colors.transparent],
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 左下小相机：更换封面入口（区别于 AppBar 的 photo_camera_outlined）
                  Positioned(
                    left: 12,
                    bottom: 8,
                    child: GestureDetector(
                      onTap: _onChangeCover,
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.25),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.photo_camera,
                            size: 16, color: OkColors.textInverse),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // 走查 7 轮：封面不再叠账号头像，只留纯封面背景
        const SizedBox(height: 8, width: double.infinity),
      ],
    );
  }
}

/// 默认封面底图：teal→blue→深蓝多 stop 对角渐变 + 两处径向光斑（层次感），
/// 由品牌 accent 令牌加深派生（纯 Flutter，无图片资源）。
class _MomDefaultCover extends StatelessWidget {
  const _MomDefaultCover();

  // 装饰色：accent 令牌向深海军蓝 lerp（保品牌同源，同时压暗保证白字可读）
  static final Color _cTeal =
      Color.lerp(OkColors.accentTeal, const Color(0xFF0A2233), 0.42)!;
  static final Color _cBlue =
      Color.lerp(OkColors.accentBlue, const Color(0xFF0A2233), 0.38)!;
  static final Color _cNavy =
      Color.lerp(OkColors.accentBlue, const Color(0xFF071522), 0.62)!;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0, 0.48, 1],
          colors: [_cTeal, _cBlue, _cNavy],
        ),
      ),
      child: const Stack(
        children: [
          // 左上径向光斑（细微提亮）
          Positioned(
            top: -46,
            left: -36,
            child: SizedBox(
              width: 200,
              height: 200,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [Colors.white24, Colors.transparent],
                    stops: [0, 1],
                  ),
                ),
              ),
            ),
          ),
          // 右中径向 teal 光晕（丰富层次）
          Positioned(
            top: -20,
            right: -60,
            child: SizedBox(
              width: 240,
              height: 240,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [OkColors.accentTeal, Colors.transparent],
                    stops: [0, 0.85],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单条动态（照稿 .mom-entry + .mom-foot）
class _MomEntry extends StatelessWidget {
  const _MomEntry({
    required this.post,
    required this.onlyMine,
    required this.onTap,
    required this.onLike,
    required this.onComment,
    this.onLongPress,
  });

  final Post post;
  final bool onlyMine;
  final VoidCallback onTap;
  final VoidCallback onLike;
  final VoidCallback onComment;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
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
                    // 蓝绿昵称（照稿 .m-name：primaryDeep）
                    Text(post.nickname,
                        style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: OkColors.primaryDeep)),
                    const SizedBox(height: 3),
                    if (post.content.isNotEmpty)
                      Text(post.content,
                          style: const TextStyle(
                              fontSize: 15,
                              height: 1.5,
                              color: OkColors.textPrimary)),
                    if (post.mediaUrls.isNotEmpty)
                      PostImageGrid(urls: post.mediaUrls),
                    // 微信式点赞行 + 评论摘要（浅灰底圆角容器，紧贴正文/九宫格下）
                    _MomSocialRows(
                      post: post,
                      onTapCommentTail: onTap,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // mom-foot：时间 + 点赞/评论（照稿 padding-left 62 对齐正文）
        Padding(
          padding: const EdgeInsets.fromLTRB(62, 6, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Builder(builder: (context) {
                  final timeText = formatMomentTime(post.createdAt);
                  // 仅自己可见动态（服务端只对作者本人返回 visibility=2）标注私密
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        timeText.isEmpty ? '刚刚'.tr : timeText,
                        style: const TextStyle(
                            fontSize: 12, color: OkColors.textTertiary),
                      ),
                      if (post.visibility == PostVisibility.private) ...[
                        const SizedBox(width: 6),
                        Text('仅自己可见'.tr,
                            style: const TextStyle(
                                fontSize: 12, color: OkColors.textTertiary)),
                      ],
                    ],
                  );
                }),
              ),
              _FootAct(
                onTap: onLike,
                on: post.isLiked,
                icon: post.isLiked ? Icons.favorite : Icons.favorite_border,
                iconOnColor: OkColors.danger,
                count: post.likeCount,
              ),
              const SizedBox(width: 14),
              _FootAct(
                onTap: onComment,
                on: false,
                icon: Icons.chat_bubble_outline,
                count: post.commentCount,
              ),
            ],
          ),
        ),
      ],
    );

    // 我的动态模式：长按 480ms 删除（OkLongPress），其余仅点击进详情
    if (onLongPress != null) {
      return OkLongPress(
        duration: momDeleteLongPress,
        onTap: onTap,
        onLongPressStart: onLongPress!,
        child: Container(color: OkColors.surface, child: body),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(color: OkColors.surface, child: body),
    );
  }
}

/// 微信式点赞行 + 评论摘要（照稿朋友圈：浅灰底圆角容器）。
/// 点赞行 likeUsers 非空才显示（空但 likeCount>0 走「等 N 人觉得很赞」兜底）；
/// 评论行最多 3 条摘要，超过加「查看全部 N 条评论 >」进详情。
class _MomSocialRows extends StatelessWidget {
  const _MomSocialRows({required this.post, this.onTapCommentTail});

  final Post post;
  final VoidCallback? onTapCommentTail;

  @override
  Widget build(BuildContext context) {
    final likeCaption = likeRowCaption(post.likeUsers, post.likeCount);
    final tail =
        commentTailCaption(post.commentCount, post.comments.length);
    if (likeCaption == null && post.comments.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: OkColors.bgChat,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (likeCaption != null) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.favorite, size: 14, color: OkColors.danger),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(likeCaption,
                        style: const TextStyle(
                            fontSize: 13,
                            height: 1.4,
                            color: OkColors.primaryDeep)),
                  ),
                ],
              ),
              if (post.comments.isNotEmpty) const SizedBox(height: 4),
            ],
            ...post.comments.map((c) => _CommentSummaryRow(comment: c)),
            if (tail != null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTapCommentTail,
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(tail,
                      style: const TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: OkColors.textSecondary)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// feed 评论摘要行（ch7 修复）：18px 圆头像（OkAvatar，相对路径走 getFullAvatarUrl）+
/// 富文本；回复行加 2px 竖线 + 缩进背景，「回复」二字用三级色，与顶级评论区分。
class _CommentSummaryRow extends StatelessWidget {
  const _CommentSummaryRow({required this.comment});

  final PostCommentSummary comment;

  @override
  Widget build(BuildContext context) {
    final c = comment;
    final name = c.nickname.isEmpty ? '有人'.tr : c.nickname;
    final replyTo =
        (c.replyToNickname ?? '').isNotEmpty ? c.replyToNickname! : null;
    final isReply = replyTo != null;

    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OkAvatar(
          name: name,
          size: OkAvatarSize.xs,
          imageUrl: (c.avatar ?? '').isNotEmpty
              ? ApiConstants.getFullAvatarUrl(c.avatar)
              : null,
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text.rich(
              TextSpan(
                style: const TextStyle(
                    fontSize: 13, height: 1.4, color: OkColors.primaryDeep),
                children: [
                  TextSpan(text: name),
                  if (isReply) ...[
                    TextSpan(
                        text: ' 回复 '.tr,
                        style: const TextStyle(color: OkColors.textTertiary)),
                    TextSpan(text: replyTo),
                  ],
                  TextSpan(text: '：${c.content}'),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    if (!isReply) {
      return Padding(padding: const EdgeInsets.only(bottom: 2), child: row);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Container(
        padding: const EdgeInsets.only(left: 6),
        decoration: const BoxDecoration(
          border: Border(
              left: BorderSide(width: 2, color: OkColors.dividerStrong)),
        ),
        child: row,
      ),
    );
  }
}

/// mom-foot 操作按钮（照稿 .mom-acts button.on → danger 红）
class _FootAct extends StatelessWidget {
  const _FootAct({
    required this.onTap,
    required this.on,
    required this.icon,
    required this.count,
    this.iconOnColor,
  });

  final VoidCallback onTap;
  final bool on;
  final IconData icon;
  final int count;
  final Color? iconOnColor;

  @override
  Widget build(BuildContext context) {
    final color = on ? (iconOnColor ?? OkColors.danger) : OkColors.textSecondary;
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          children: [
            Icon(icon, size: 16, color: color),
            if (count > 0) ...[
              const SizedBox(width: 4),
              Text('$count',
                  style: TextStyle(fontSize: 12, color: color)),
            ],
          ],
        ),
      ),
    );
  }
}
