import 'package:json_annotation/json_annotation.dart';

part 'friend.g.dart';

// 好友信息模型
@JsonSerializable()
class Friend {
  final String friendId;
  final String? friendName;
  final String? friendFullName;
  final String? remark; // 好友备注
  final String? friendAvatar;
  final int? friendSex; // 0-女，1-男，-1-未知
  final bool? blackFlag;
  final DateTime? createTime;
  final String? personSign; // 个性签名（走查 7 轮）
  final bool? online; // 在线状态：按登录路由判定（走查 7 轮）
  final int? userStatus; // 展示状态 0在线/1忙碌/2睡觉/3追剧中/4学习中/5离线（user-status-sync：服务端已归一化，连接离线=5；null=老服务端未透出）

  Friend({
    required this.friendId,
    this.friendName,
    this.friendFullName,
    this.remark,
    this.friendAvatar,
    this.friendSex,
    this.blackFlag,
    this.createTime,
    this.personSign,
    this.online,
    this.userStatus,
  });

  factory Friend.fromJson(Map<String, dynamic> json) => _$FriendFromJson(json);

  Map<String, dynamic> toJson() => _$FriendToJson(this);

  /// PP-033/PP-036：标准 copyWith——不传的字段保留原值（与 UserInfo.copyWith 同款模式）。
  Friend copyWith({
    String? friendId,
    String? friendName,
    String? friendFullName,
    String? remark,
    String? friendAvatar,
    int? friendSex,
    bool? blackFlag,
    DateTime? createTime,
    String? personSign,
    bool? online,
    int? userStatus,
  }) {
    return Friend(
      friendId: friendId ?? this.friendId,
      friendName: friendName ?? this.friendName,
      friendFullName: friendFullName ?? this.friendFullName,
      remark: remark ?? this.remark,
      friendAvatar: friendAvatar ?? this.friendAvatar,
      friendSex: friendSex ?? this.friendSex,
      blackFlag: blackFlag ?? this.blackFlag,
      createTime: createTime ?? this.createTime,
      personSign: personSign ?? this.personSign,
      online: online ?? this.online,
      userStatus: userStatus ?? this.userStatus,
    );
  }

  String get displayName {
    // 备注 > 全称 > 用户名 > userId；空串/空白串备注视为未设置
    if (remark != null && remark!.trim().isNotEmpty) {
      return remark!;
    }
    return friendFullName ?? friendName ?? friendId;
  }
  String get sexText {
    switch (friendSex) {
      case 0:
        return '女';
      case 1:
        return '男';
      default:
        return '未知';
    }
  }
}
