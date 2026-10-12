/// 好友今日打卡明细（走查 7 轮）：GET /api/checkin/friends/today/detail
class CheckinFriendToday {
  const CheckinFriendToday({
    required this.friendId,
    this.friendName,
    this.friendFullName,
    this.friendAvatar,
    required this.habitKey,
    required this.habitName,
    this.checkinTime,
  });

  final String friendId;
  final String? friendName;
  final String? friendFullName;
  final String? friendAvatar;
  final String habitKey;
  final String habitName;
  final String? checkinTime;

  /// 显示名：全称 > 用户名 > id 兜底
  String get displayName =>
      (friendFullName?.isNotEmpty ?? false)
          ? friendFullName!
          : ((friendName?.isNotEmpty ?? false) ? friendName! : friendId);

  factory CheckinFriendToday.fromJson(Map<String, dynamic> json) {
    return CheckinFriendToday(
      friendId: json['friendId']?.toString() ?? '',
      friendName: json['friendName']?.toString(),
      friendFullName: json['friendFullName']?.toString(),
      friendAvatar: json['friendAvatar']?.toString(),
      habitKey: json['habitKey']?.toString() ?? '',
      habitName: json['habitName']?.toString() ?? '',
      checkinTime: json['checkinTime']?.toString(),
    );
  }
}
