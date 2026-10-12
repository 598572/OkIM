import 'dart:convert';
import 'package:get/get.dart';

/// 朋友圈可见性三档（与服务端 PostVisibility 对齐）。
/// 0=仅好友可见(默认) 1=公开 2=仅自己可见（仅作者本人可见）
abstract final class PostVisibility {
  static const int friendsOnly = 0;
  static const int public = 1;
  static const int private = 2;

  /// 展示名（发布面板「谁可以看」+ 列表私密标注共用）
  static String label(int v) => switch (v) {
        public => '公开'.tr,
        private => '仅自己可见'.tr,
        _ => '仅好友可见'.tr,
      };
}

/// 帖子列表/详情 VO 自带的评论摘要（最近 3 条，微信朋友圈样式）。
/// 与完整 [Comment] 模型相比是轻量版：无 id/likeCount，仅用于 feed 直显。
class PostCommentSummary {
  final String userId;
  final String nickname;
  final String content;
  /// 回复的目标用户昵称（顶级评论为空）
  final String? replyToNickname;
  /// 评论者头像（服务端返回相对路径，渲染时走 getFullAvatarUrl）
  final String? avatar;

  const PostCommentSummary({
    this.userId = '',
    this.nickname = '',
    this.content = '',
    this.replyToNickname,
    this.avatar,
  });

  factory PostCommentSummary.fromJson(Map<String, dynamic> json) {
    return PostCommentSummary(
      userId: json['userId']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      replyToNickname: json['replyToNickname']?.toString(),
      avatar: json['avatar']?.toString(),
    );
  }

  PostCommentSummary copyWith({
    String? userId,
    String? nickname,
    String? content,
    String? replyToNickname,
    String? avatar,
  }) {
    return PostCommentSummary(
      userId: userId ?? this.userId,
      nickname: nickname ?? this.nickname,
      content: content ?? this.content,
      replyToNickname: replyToNickname ?? this.replyToNickname,
      avatar: avatar ?? this.avatar,
    );
  }
}

class Post {
  final String id;
  final String userId;
  final String? circleId;
  final String content;
  final List<String> mediaUrls;
  final String? voiceUrl;
  final int? voiceDuration;
  final int postType; // 0-图文, 1-视频, 2-语音
  /// 可见性：0=仅好友可见(默认)/1=公开/2=仅自己可见
  final int visibility;
  final int likeCount;
  final int commentCount;
  final int shareCount;
  final int status;
  final String createdAt;
  final String nickname;
  final String? avatar;
  final bool isLiked;

  /// 点赞人昵称（服务端最多 10 个，按点赞时间正序；feed 直显点赞行）
  final List<String> likeUsers;

  /// 评论摘要（服务端最近 3 条；feed 直显评论行）
  final List<PostCommentSummary> comments;

  Post({
    required this.id,
    required this.userId,
    this.circleId,
    required this.content,
    this.mediaUrls = const [],
    this.voiceUrl,
    this.voiceDuration,
    this.postType = 0,
    this.visibility = 0,
    this.likeCount = 0,
    this.commentCount = 0,
    this.shareCount = 0,
    this.status = 1,
    this.createdAt = '',
    this.nickname = '',
    this.avatar,
    this.isLiked = false,
    this.likeUsers = const [],
    this.comments = const [],
  });

  /// 是否「仅自己可见」动态（服务端只对作者本人返回 visibility=2）
  bool get isPrivate => visibility == PostVisibility.private;

  factory Post.fromJson(Map<String, dynamic> json) {
    return Post(
      id: json['id']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      circleId: json['circleId']?.toString(),
      content: json['content']?.toString() ?? '',
      mediaUrls: _parseMediaUrls(json['mediaUrls']),
      voiceUrl: json['voiceUrl']?.toString(),
      voiceDuration: json['voiceDuration'],
      postType: json['postType'] ?? 0,
      visibility: _parseVisibility(json['visibility']),
      likeCount: json['likeCount'] ?? 0,
      commentCount: json['commentCount'] ?? 0,
      shareCount: json['shareCount'] ?? 0,
      status: json['status'] ?? 1,
      createdAt: json['createdAt']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      avatar: json['avatar']?.toString(),
      isLiked: json['isLiked'] ?? false,
      likeUsers: (json['likeUsers'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      comments: (json['comments'] as List<dynamic>? ?? const [])
          .map((e) =>
              PostCommentSummary.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  /// 服务端 mediaUrls 序列化为 JSON 数组字符串（如 `["http://..."]`），
  /// 旧数据/异常数据可能是逗号分隔串：先按 JSON 解析，失败退回 split(',')。
  static List<String> _parseMediaUrls(dynamic value) {
    if (value is List) return value.map((e) => e.toString()).toList();
    if (value is String && value.isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is List) {
          return decoded.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
        }
      } catch (_) {
        // 非 JSON 格式，走逗号分隔兜底
      }
      return value.split(',').where((s) => s.isNotEmpty).toList();
    }
    return [];
  }

  /// visibility 解析：缺失/未知（非 0/1/2）一律按 0（仅好友可见），旧数据不崩
  static int _parseVisibility(dynamic v) {
    final raw = v is int ? v : int.tryParse(v?.toString() ?? '');
    if (raw == null || (raw != 0 && raw != 1 && raw != 2)) return 0;
    return raw;
  }

  Post copyWith({
    String? id,
    String? userId,
    String? circleId,
    String? content,
    List<String>? mediaUrls,
    String? voiceUrl,
    int? voiceDuration,
    int? postType,
    int? visibility,
    int? likeCount,
    int? commentCount,
    int? shareCount,
    int? status,
    String? createdAt,
    String? nickname,
    String? avatar,
    bool? isLiked,
    List<String>? likeUsers,
    List<PostCommentSummary>? comments,
  }) {
    return Post(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      circleId: circleId ?? this.circleId,
      content: content ?? this.content,
      mediaUrls: mediaUrls ?? this.mediaUrls,
      voiceUrl: voiceUrl ?? this.voiceUrl,
      voiceDuration: voiceDuration ?? this.voiceDuration,
      postType: postType ?? this.postType,
      visibility: visibility ?? this.visibility,
      likeCount: likeCount ?? this.likeCount,
      commentCount: commentCount ?? this.commentCount,
      shareCount: shareCount ?? this.shareCount,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      nickname: nickname ?? this.nickname,
      avatar: avatar ?? this.avatar,
      isLiked: isLiked ?? this.isLiked,
      likeUsers: likeUsers ?? this.likeUsers,
      comments: comments ?? this.comments,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'userId': userId,
      'circleId': circleId,
      'content': content,
      'mediaUrls': mediaUrls,
      'voiceUrl': voiceUrl,
      'voiceDuration': voiceDuration,
      'postType': postType,
      'visibility': visibility,
      'likeCount': likeCount,
      'commentCount': commentCount,
      'shareCount': shareCount,
      'status': status,
      'createdAt': createdAt,
      'nickname': nickname,
      'avatar': avatar,
      'isLiked': isLiked,
      'likeUsers': likeUsers,
      'comments': comments
          .map((c) => {
                'userId': c.userId,
                'nickname': c.nickname,
                'content': c.content,
                'replyToNickname': c.replyToNickname,
              })
          .toList(),
    };
  }
}
