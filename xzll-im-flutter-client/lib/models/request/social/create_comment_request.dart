class CreateCommentRequest {
  final String postId;
  final String content;
  final String? parentId;
  /// 回复的目标用户 id（微信式楼层「A 回复 B」）
  final String? replyToUserId;

  CreateCommentRequest({
    required this.postId,
    required this.content,
    this.parentId,
    this.replyToUserId,
  });

  Map<String, dynamic> toJson() {
    return {
      'postId': postId,
      'content': content,
      'parentId': parentId,
      'replyToUserId': replyToUserId,
    };
  }
}
