class Comment {
  final String id;
  final String postId;
  final String userId;
  final String? parentId;
  /// 回复的目标用户 id（楼层「A 回复 B」的 B）
  final String? replyToUserId;
  final String content;
  final int likeCount;
  final String createdAt;
  final String nickname;
  final String? avatar;
  /// 回复的目标用户昵称（服务端 join 返回）
  final String replyToNickname;

  Comment({
    required this.id,
    required this.postId,
    required this.userId,
    this.parentId,
    this.replyToUserId,
    required this.content,
    this.likeCount = 0,
    this.createdAt = '',
    this.nickname = '',
    this.avatar,
    this.replyToNickname = '',
  });

  factory Comment.fromJson(Map<String, dynamic> json) {
    return Comment(
      id: json['id']?.toString() ?? '',
      postId: json['postId']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      parentId: json['parentId']?.toString(),
      replyToUserId: json['replyToUserId']?.toString(),
      content: json['content']?.toString() ?? '',
      likeCount: json['likeCount'] ?? 0,
      createdAt: json['createdAt']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      avatar: json['avatar']?.toString(),
      replyToNickname: json['replyToNickname']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'postId': postId,
      'userId': userId,
      'parentId': parentId,
      'replyToUserId': replyToUserId,
      'content': content,
      'likeCount': likeCount,
      'createdAt': createdAt,
      'nickname': nickname,
      'avatar': avatar,
      'replyToNickname': replyToNickname,
    };
  }
}
