/// IM用户模型
class XZLLIMUser {
  /// 用户ID（雪花算法）
  final String id;

  /// 用户名
  final String username;

  /// 昵称
  final String nickname;

  /// 头像URL
  final String? avatar;

  /// 手机号
  final String? phone;

  /// 邮箱
  final String? email;

  XZLLIMUser({
    required this.id,
    required this.username,
    required this.nickname,
    this.avatar,
    this.phone,
    this.email,
  });

  /// 复制用户并修改部分字段
  XZLLIMUser copyWith({
    String? id,
    String? username,
    String? nickname,
    String? avatar,
    String? phone,
    String? email,
  }) {
    return XZLLIMUser(
      id: id ?? this.id,
      username: username ?? this.username,
      nickname: nickname ?? this.nickname,
      avatar: avatar ?? this.avatar,
      phone: phone ?? this.phone,
      email: email ?? this.email,
    );
  }

  @override
  String toString() {
    return 'XZLLIMUser{id: $id, username: $username, nickname: $nickname, avatar: $avatar}';
  }

  /// 转换为JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'username': username,
      'nickname': nickname,
      'avatar': avatar,
      'phone': phone,
      'email': email,
    };
  }

  /// 从JSON创建
  factory XZLLIMUser.fromJson(Map<String, dynamic> json) {
    return XZLLIMUser(
      id: json['id'] as String,
      username: json['username'] as String,
      nickname: json['nickname'] as String,
      avatar: json['avatar'] as String?,
      phone: json['phone'] as String?,
      email: json['email'] as String?,
    );
  }
}

/// IM会话模型
class XZLLIMConversation {
  /// 会话ID
  final String chatId;

  /// 会话名称（对方昵称或群名）
  final String name;

  /// 会话头像
  final String? avatar;

  /// 最后一条消息内容
  final String lastMessage;

  /// 最后一条消息类型
  final int lastMsgFormat;

  /// 最后一条消息ID
  final String? lastMsgId;

  /// 最后一条消息时间
  final DateTime? lastMsgTime;

  /// 未读消息数
  final int unreadCount;

  /// 当前用户ID
  final String userId;

  /// 目标用户ID（单聊）
  final String? targetUserId;

  /// 目标用户昵称
  final String? targetUserName;

  /// 目标用户头像
  final String? targetUserAvatar;

  XZLLIMConversation({
    required this.chatId,
    required this.name,
    this.avatar,
    required this.lastMessage,
    required this.lastMsgFormat,
    this.lastMsgId,
    this.lastMsgTime,
    required this.unreadCount,
    required this.userId,
    this.targetUserId,
    this.targetUserName,
    this.targetUserAvatar,
  });

  /// 是否为单聊
  bool get isSingleChat => targetUserId != null;

  /// 复制会话并修改部分字段
  XZLLIMConversation copyWith({
    String? chatId,
    String? name,
    String? avatar,
    String? lastMessage,
    int? lastMsgFormat,
    String? lastMsgId,
    DateTime? lastMsgTime,
    int? unreadCount,
    String? userId,
    String? targetUserId,
    String? targetUserName,
    String? targetUserAvatar,
  }) {
    return XZLLIMConversation(
      chatId: chatId ?? this.chatId,
      name: name ?? this.name,
      avatar: avatar ?? this.avatar,
      lastMessage: lastMessage ?? this.lastMessage,
      lastMsgFormat: lastMsgFormat ?? this.lastMsgFormat,
      lastMsgId: lastMsgId ?? this.lastMsgId,
      lastMsgTime: lastMsgTime ?? this.lastMsgTime,
      unreadCount: unreadCount ?? this.unreadCount,
      userId: userId ?? this.userId,
      targetUserId: targetUserId ?? this.targetUserId,
      targetUserName: targetUserName ?? this.targetUserName,
      targetUserAvatar: targetUserAvatar ?? this.targetUserAvatar,
    );
  }

  @override
  String toString() {
    return 'XZLLIMConversation{chatId: $chatId, name: $name, lastMessage: $lastMessage, unreadCount: $unreadCount}';
  }

  /// 转换为JSON
  Map<String, dynamic> toJson() {
    return {
      'chatId': chatId,
      'name': name,
      'avatar': avatar,
      'lastMessage': lastMessage,
      'lastMsgFormat': lastMsgFormat,
      'lastMsgId': lastMsgId,
      'lastMsgTime': lastMsgTime?.millisecondsSinceEpoch,
      'unreadCount': unreadCount,
      'userId': userId,
      'targetUserId': targetUserId,
      'targetUserName': targetUserName,
      'targetUserAvatar': targetUserAvatar,
    };
  }

  /// 从JSON创建
  factory XZLLIMConversation.fromJson(Map<String, dynamic> json) {
    return XZLLIMConversation(
      chatId: json['chatId'] as String,
      name: json['name'] as String,
      avatar: json['avatar'] as String?,
      lastMessage: json['lastMessage'] as String,
      lastMsgFormat: json['lastMsgFormat'] as int,
      lastMsgId: json['lastMsgId'] as String?,
      lastMsgTime: json['lastMsgTime'] != null
          ? DateTime.fromMillisecondsSinceEpoch(json['lastMsgTime'] as int)
          : null,
      unreadCount: json['unreadCount'] as int,
      userId: json['userId'] as String,
      targetUserId: json['targetUserId'] as String?,
      targetUserName: json['targetUserName'] as String?,
      targetUserAvatar: json['targetUserAvatar'] as String?,
    );
  }
}
