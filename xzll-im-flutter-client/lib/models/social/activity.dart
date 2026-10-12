class Activity {
  final String id;
  final String userId;
  final String title;
  final String? description;
  final int activityType;
  final String? location;
  final double? longitude;
  final double? latitude;
  final String activityTime;
  final int maxMembers;
  final int joinedCount;
  final int status;
  final String createdAt;
  final String nickname;
  final String? avatar;
  final bool isJoined;
  final double distance;

  Activity({
    required this.id,
    required this.userId,
    required this.title,
    this.description,
    required this.activityType,
    this.location,
    this.longitude,
    this.latitude,
    this.activityTime = '',
    this.maxMembers = 0,
    this.joinedCount = 0,
    this.status = 1,
    this.createdAt = '',
    this.nickname = '',
    this.avatar,
    this.isJoined = false,
    this.distance = 0,
  });

  factory Activity.fromJson(Map<String, dynamic> json) {
    return Activity(
      id: json['id']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString(),
      activityType: _parseInt(json['activityType']),
      location: json['location']?.toString(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      latitude: (json['latitude'] as num?)?.toDouble(),
      activityTime: json['activityTime']?.toString() ?? '',
      maxMembers: json['maxMembers'] ?? 0,
      joinedCount: json['joinedCount'] ?? 0,
      status: json['status'] ?? 1,
      createdAt: json['createdAt']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      avatar: json['avatar']?.toString(),
      isJoined: json['isJoined'] ?? false,
      distance: (json['distance'] as num?)?.toDouble() ?? 0,
    );
  }

  static int _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'userId': userId,
      'title': title,
      'description': description,
      'activityType': activityType,
      'location': location,
      'longitude': longitude,
      'latitude': latitude,
      'activityTime': activityTime,
      'maxMembers': maxMembers,
      'joinedCount': joinedCount,
      'status': status,
      'createdAt': createdAt,
      'nickname': nickname,
      'avatar': avatar,
      'isJoined': isJoined,
      'distance': distance,
    };
  }
}
