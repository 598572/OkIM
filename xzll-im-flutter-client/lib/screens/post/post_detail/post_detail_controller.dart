import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/social/comment.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/models/social/post_like.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_comment_request.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/moments_logic.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

class PostDetailController extends GetxController {
  PostDetailController({SocialService? service})
      : _service = service ?? SocialService();

  final SocialService _service;

  final Rx<Post?> post = Rx<Post?>(null);
  final RxList<Comment> comments = <Comment>[].obs;
  /// 点赞用户（接 GET /post/likes/{postId}，点赞墙头像叠列）
  final RxList<PostLike> likers = <PostLike>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool isLoadingComments = false.obs;
  /// 点赞请求在途（PP-085：驱动按钮禁用 + 挡住连点）
  final RxBool isLiking = false.obs;
  /// 评论提交在途（PP-085：服务端无幂等，连点会落重复评论）
  final RxBool isSubmitting = false.obs;
  final RxInt commentPage = 1.obs;
  final RxBool hasMoreComments = true.obs;
  final commentController = TextEditingController();
  /// 回复模式：目标评论 id（非空 = 回复中）
  final RxString replyToId = ''.obs;
  /// 回复模式：目标评论作者 id（提交给 replyToUserId）
  final RxString replyToUserId = ''.obs;
  /// 回复模式：目标昵称（输入框「回复 @B」前缀）
  final RxString replyToNickname = ''.obs;

  /// Get.arguments 是惰性快照，页面内任何 toast/snackbar 触发路由参数重建后
  /// 可能读到 null：onInit 一次性捕获（走查实锤：toast 后详情请求 404）
  late final String postId = Get.arguments as String? ?? '';

  /// 点赞墙名字串（真实点赞用户）
  List<String> get likerNames => [for (final l in likers) l.nickname];

  /// 当前登录用户 id（PP-017：删除入口仅作者可见）
  String get currentUserId =>
      Get.isRegistered<AppData>() ? Get.find<AppData>().user.value.id : '';

  /// 是否是本条动态的作者（PP-017）
  bool get isOwner =>
      post.value != null &&
      post.value!.userId.isNotEmpty &&
      post.value!.userId == currentUserId;

  /// 输入框提示：回复模式 → 「回复 @B」，否则「评论…」
  String get commentHint => replyToId.isEmpty
      ? '评论…'.tr
      : '回复 @@nickname'.trParams({
          'nickname': replyToNickname.isEmpty
              ? '对方'.tr
              : replyToNickname.value,
        });

  @override
  void onInit() {
    super.onInit();
    loadDetail();
  }

  @override
  void onClose() {
    commentController.dispose();
    super.onClose();
  }

  Future<void> loadDetail() async {
    if (postId.isEmpty) {
      OkToast.showToast('缺少动态 ID，无法加载详情'.tr, err: true);
      return;
    }
    isLoading(true);
    try {
      final result = await _service.getPostDetail(postId);
      if (result.success && result.data != null) {
        post(Post.fromJson(result.data!));
      }
      await Future.wait([loadComments(), loadLikes()]);
    } finally {
      isLoading(false);
    }
  }

  Future<void> loadLikes() async {
    final result = await _service.getPostLikes(postId);
    if (result.success && result.data != null) {
      likers.assignAll(result.data!);
    }
  }

  Future<void> loadComments() async {
    isLoadingComments(true);
    try {
      final result = await _service.getComments(postId, page: commentPage.value);
      if (result.success && result.data != null) {
        final list = result.data!['records'] as List<dynamic>? ?? [];
        comments.addAll(list.map((e) => Comment.fromJson(e)));
        if (list.isEmpty) {
          hasMoreComments(false);
        } else {
          commentPage(commentPage.value + 1);
        }
      }
    } finally {
      isLoadingComments(false);
    }
  }

  Future<void> toggleLike() async {
    if (post.value == null) return;
    // PP-085：服务端是 toggleLike（真切换），在途期间的连点会「点赞→取消」来回抵消，
    // 用户只看到「点了没反应」。挡在途重入。
    if (isLiking.value) return;
    isLiking(true);
    try {
      await _toggleLikeOnce();
    } finally {
      isLiking(false);
    }
  }

  Future<void> _toggleLikeOnce() async {
    final result = await _service.likePost(postId);
    if (!result.success) {
      OkToast.showToast(result.message ?? '操作失败'.tr, err: true);
      return;
    }
    final p = post.value!;
    post(Post(
      id: p.id, userId: p.userId, circleId: p.circleId, content: p.content,
      mediaUrls: p.mediaUrls, voiceUrl: p.voiceUrl, voiceDuration: p.voiceDuration,
      postType: p.postType, likeCount: p.isLiked ? p.likeCount - 1 : p.likeCount + 1,
      commentCount: p.commentCount, shareCount: p.shareCount, status: p.status,
      createdAt: p.createdAt, nickname: p.nickname, avatar: p.avatar, isLiked: !p.isLiked,
    ));
    // PP-016：点赞后点赞墙立即刷新（原先要点赞墙只在进页时加载，
    // 点完赞不出现自己，需退出重进）
    await loadLikes();
  }

  Future<void> submitComment() async {
    // PP-085：服务端 addComment 是裸 insert、无幂等，在途连点会落**两条重复评论**。
    if (isSubmitting.value) return;
    final content = commentController.text.trim();
    if (content.isEmpty) return;
    final error = validateReplySubmit(
      content: content,
      inReplyMode: replyToNickname.isNotEmpty,
      replyToId: replyToId.value,
    );
    if (error != null) {
      OkToast.showToast(error, err: true);
      return;
    }

    isSubmitting(true);
    try {
      final result = await _service.commentPost(CreateCommentRequest(
        postId: postId,
        content: content,
        parentId: replyToId.value.isEmpty ? null : replyToId.value,
        replyToUserId: replyToUserId.value.isEmpty ? null : replyToUserId.value,
      ));

      if (result.success) {
        commentController.clear();
        _exitReplyMode();
        // 重新加载评论
        comments.clear();
        commentPage(1);
        hasMoreComments(true);
        await loadComments();
        OkToast.showToast('评论已发送'.tr);
      } else {
        OkToast.showToast(result.message ?? '评论失败'.tr, err: true);
      }
    } finally {
      isSubmitting(false);
    }
  }

  /// 点评论 → 回复模式：parentId = 该评论 id，回复目标 = 该评论作者
  void setReplyTo(Comment comment) {
    replyToId(comment.id);
    replyToUserId(comment.userId);
    replyToNickname(comment.nickname);
  }

  void _exitReplyMode() {
    replyToId('');
    replyToUserId('');
    replyToNickname('');
  }

  /// 回复 chip 上的 ✕：清回复目标，回到发评论
  void clearReply() => _exitReplyMode();

  Future<void> deletePost() async {
    final result = await _service.deletePost(postId);
    if (result.success) {
      Get.back(result: true);
      OkToast.showToast('已删除'.tr);
    } else {
      OkToast.showToast(result.message ?? '删除失败'.tr, err: true);
    }
  }
}
