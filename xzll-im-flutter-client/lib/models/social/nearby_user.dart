class NearbyUser {
  final String userId;
  final String nickname;
  final String? avatar;
  final double distance;
  final String? interests;
  final String? sign;
  final bool isNew;
  /// 性别（'男'/'女'；服务端未返回时为 null，性别筛选仅在「全部」出现）
  final String? gender;

  /// 最近一次上报位置的时间（服务端 lastActiveAt，ISO 或带空格两种格式）。
  /// UI 用它显示「x 分钟前 / x 小时前」，替代服务端从不填充的 isNew。
  final DateTime? lastActiveAt;

  NearbyUser({
    required this.userId,
    required this.nickname,
    this.avatar,
    this.distance = 0,
    this.interests,
    this.sign,
    this.isNew = false,
    this.gender,
    this.lastActiveAt,
  });

  factory NearbyUser.fromJson(Map<String, dynamic> json) {
    return NearbyUser(
      userId: json['userId']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      avatar: json['avatar']?.toString(),
      distance: (json['distance'] as num?)?.toDouble() ?? 0,
      interests: json['interests']?.toString(),
      sign: json['sign']?.toString(),
      isNew: json['isNew'] == true || json['new'] == true,
      gender: json['gender']?.toString(),
      lastActiveAt: _parseActiveAt(json['lastActiveAt']?.toString()),
    );
  }

  /// 兼容 Spring Boot LocalDateTime 两种序列化：ISO（T 分隔）与空格分隔
  static DateTime? _parseActiveAt(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
    return DateTime.tryParse(raw.replaceFirst(' ', 'T'));
  }

  Map<String, dynamic> toJson() {
    return {
      'userId': userId,
      'nickname': nickname,
      'avatar': avatar,
      'distance': distance,
      'interests': interests,
      'sign': sign,
      if (gender != null) 'gender': gender,
    };
  }
}
