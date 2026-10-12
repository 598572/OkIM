/// 群广场推荐群模型（D4）：服务端 PlazaGroupDTO 字段 + null 安全兜底
class PlazaGroup {
  const PlazaGroup({
    this.groupId = '',
    required this.groupName,
    this.memberCount = 0,
    this.category = 'interest',
    this.onlineCount = 0,
    this.joined = false,
    this.icon,
  });

  /// 群组ID
  final String groupId;

  /// 群名称
  final String groupName;

  /// 成员数
  final int memberCount;

  /// 分类：city-同城群组 / interest-兴趣圈子
  final String category;

  /// 在线人数（0 = 不展示在线标记；服务端预留恒 0）
  final int onlineCount;

  /// 当前用户是否已加入
  final bool joined;

  /// 群头像（服务端 S6 补 icon 字段；空时 UI 用群名首字兜底）
  final String? icon;

  factory PlazaGroup.fromJson(Map<String, dynamic> json) {
    return PlazaGroup(
      groupId: json['groupId'] as String? ?? '',
      groupName: json['groupName'] as String? ?? '',
      memberCount: json['memberCount'] as int? ?? 0,
      category: json['category'] as String? ?? 'interest',
      onlineCount: json['onlineCount'] as int? ?? 0,
      joined: json['joined'] as bool? ?? false,
      icon: json['icon']?.toString(),
    );
  }

  PlazaGroup copyWith({bool? joined}) {
    return PlazaGroup(
      groupId: groupId,
      groupName: groupName,
      memberCount: memberCount,
      category: category,
      onlineCount: onlineCount,
      joined: joined ?? this.joined,
      icon: icon,
    );
  }
}
