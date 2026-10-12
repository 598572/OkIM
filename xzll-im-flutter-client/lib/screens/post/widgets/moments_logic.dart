/// 朋友圈/动态详情纯逻辑（可单测）。
///
/// - 「等 N 人觉得很赞」文案（openMomDetail .md-likes）
/// - 九宫格图片尺寸计算（微信规则 §3.3：1 张 2/3 宽 / 2 张 1×2 / 3 张 1×3 / 4-9 张 3 列）
/// - 「我的动态」过滤（renderMoments(onlyMine)：m.u==='阿航' → userId 相等）
library;

import 'dart:ui' show Size;

import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';

/// 点赞墙副文案：「等 N 人觉得很赞」；无赞时降级为引导文案。
String likeWallCaption(int likes) {
  if (likes <= 0) return '还没有人觉得很赞'.tr;
  return '等 @likes 人觉得很赞'.trParams({'likes': '$likes'});
}

/// 帖子详情点赞数文案（openPostDetail：`p.likes + ' 人点赞'`）。
String postLikeCaption(int likes) {
  if (likes <= 0) return '暂时还没有人点赞'.tr;
  return '@likes 人点赞'.trParams({'likes': '$likes'});
}

/// 多图九宫格单格边长（微信规则 §3.3，8px 间隔）。
///
/// 2 张 → 1 行 2 列方形；3 张 → 1 行 3 列方形；4-9 张 → 3 列网格折行。
/// [availableWidth] 为内容区宽度；1 张图不适用（走 [momentSingleImageSize]），返回 0。
double momentGridSide(double availableWidth, int count, {double gap = 8}) {
  if (count <= 1 || availableWidth <= 0) return 0;
  final cross = count < 3 ? count : 3;
  final side = (availableWidth - (cross - 1) * gap) / cross;
  return side > 0 ? side : 0;
}

/// 单图尺寸（微信规则 §3.3）：宽 ≤ 内容宽 2/3，高按原图比例 max 300。
///
/// 服务端 mediaUrls 无原图尺寸信息 → 降级为固定高 [maxHeight]（Image fit cover 裁剪）。
Size momentSingleImageSize(double availableWidth, {double maxHeight = 300}) {
  if (availableWidth <= 0) return Size.zero;
  final w = availableWidth * 2 / 3;
  return Size(w, maxHeight);
}

/// 「我的动态」过滤：仅保留当前用户发布的动态（照稿 onlyMine 分支）。
///
/// [currentUserId] 为空时不过滤（返回原列表引用）。
List<T> filterMine<T>(List<T> posts, String? currentUserId,
    {required String Function(T) userIdOf}) {
  if (currentUserId == null || currentUserId.isEmpty) return posts;
  return posts.where((p) => userIdOf(p) == currentUserId).toList();
}

/// feed 直显点赞行文案（微信朋友圈样式）：`♡ 昵称1、昵称2`。
///
/// - likeUsers 非空 → 昵称顿号拼接（服务端最多 10 个）
/// - likeUsers 为空但 likeCount > 0 → 「等 N 人觉得很赞」兜底
/// - 两者皆空 → null（不渲染点赞行）
String? likeRowCaption(List<String> likeUsers, int likeCount) {
  if (likeUsers.isNotEmpty) {
    return likeUsers.where((n) => n.isNotEmpty).join('、');
  }
  if (likeCount > 0) return '等 @likes 人觉得很赞'.trParams({'likes': '$likeCount'});
  return null;
}

/// feed 直显评论行文案：
/// - 顶级评论：`昵称：内容`
/// - 回复评论：`昵称 回复 回复对象昵称：内容`（replyToNickname 为空走顶级）
String commentRowText(PostCommentSummary c) {
  final name = c.nickname.isEmpty ? '有人' : c.nickname;
  final replyTo = c.replyToNickname;
  if (replyTo == null || replyTo.isEmpty) {
    return '$name：${c.content}';
  }
  return '$name 回复 $replyTo：${c.content}';
}

/// 评论摘要末尾「查看全部 N 条评论 >」：总数不超过已展示条数时返回 null（不渲染）。
String? commentTailCaption(int commentCount, int shownCount) {
  if (commentCount > shownCount) {
    return '查看全部 @count 条评论 >'.trParams({'count': '$commentCount'});
  }
  return null;
}

/// 长按删除触发时长（照稿 pointerdown setTimeout 480ms）。
const Duration momDeleteLongPress = Duration(milliseconds: 480);

/// 评论/回复提交前校验：
/// - 空内容 → null（调用方自行短路，不发请求）
/// - 处于回复态（[inReplyMode]）但 replyToId 为空（目标已失效）→ 返回错误文案阻止提交，
///   防止把回复降级成顶级评论parentId丢失（走查实锤：回复评论没带 parentId）
String? validateReplySubmit({
  required String content,
  required bool inReplyMode,
  required String replyToId,
}) {
  if (content.trim().isEmpty) return null;
  if (inReplyMode && replyToId.isEmpty) {
    return '回复目标已失效，请重新点击要回复的评论'.tr;
  }
  return null;
}
