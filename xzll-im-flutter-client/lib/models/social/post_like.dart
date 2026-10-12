/// 点赞用户（服务端 GET /api/post/likes/{postId} 返回项）。
class PostLike {
  final String userId;
  final String nickname;
  final String? avatar;
  final String createdAt;

  PostLike({
    required this.userId,
    this.nickname = '',
    this.avatar,
    this.createdAt = '',
  });

  factory PostLike.fromJson(Map<String, dynamic> json) {
    return PostLike(
      userId: json['userId']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      avatar: json['avatar']?.toString(),
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }
}
