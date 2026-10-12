class CircleMember {
  final String userId;
  final String nickname;
  final String? avatar;
  final int role; // 0-普通成员, 1-管理员, 2-圈主
  final String joinedAt;

  CircleMember({
    required this.userId,
    required this.nickname,
    this.avatar,
    this.role = 0,
    this.joinedAt = '',
  });

  factory CircleMember.fromJson(Map<String, dynamic> json) {
    return CircleMember(
      userId: json['userId']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      avatar: json['avatar']?.toString(),
      role: json['role'] ?? 0,
      joinedAt: json['joinedAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'userId': userId,
      'nickname': nickname,
      'avatar': avatar,
      'role': role,
      'joinedAt': joinedAt,
    };
  }
}
