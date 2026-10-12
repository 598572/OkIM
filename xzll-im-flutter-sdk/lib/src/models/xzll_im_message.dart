/// IM消息类型枚举
/// 与后端 MsgFormatEnum 严格对齐：
/// TEXT=1, VOICE=2, LOCATION=3, IMAGE=4, VIDEO=5, FILE=6,
/// EMOJI=7, LINK=8, SYSTEM=9, RECALL=10, MERGE_FORWARD=11
enum XZLLMessageType {
  text(1, '文本'),
  voice(2, '语音'),
  location(3, '位置'),
  image(4, '图片'),
  video(5, '视频'),
  file(6, '文件'),
  emoji(7, '表情'),
  link(8, '链接'),
  system(9, '系统'),
  recall(10, '撤回'),
  mergeForward(11, '合并转发'),
  custom(99, '自定义');

  final int code;
  final String description;

  const XZLLMessageType(this.code, this.description);

  static XZLLMessageType fromCode(int code) {
    return XZLLMessageType.values.firstWhere(
      (type) => type.code == code,
      orElse: () => XZLLMessageType.custom,
    );
  }

  /// 返回适合会话列表展示的内容预览文字
  /// [format] 消息格式码  [content] 消息原始内容（非文本类型为JSON字符串）
  static String contentPreview(int format, String content) {
    switch (format) {
      case 1:  // text
        return content.length > 30 ? '${content.substring(0, 30)}...' : content;
      case 2:  return '[语音]';
      case 3:  return '[位置]';
      case 4:  return '[图片]';
      case 5:  return '[视频]';
      case 6:  return '[文件]';
      case 7:  return '[表情]';
      case 8:  return '[链接]';
      case 9:  return content.isNotEmpty ? content : '[系统消息]';
      case 10: return '[撤回了一条消息]';
      case 11: return '[聊天记录]';
      default: return '[消息]';
    }
  }
}

/// IM消息状态枚举
enum XZLLMessageStatus {
  sending(0, '发送中'),
  serverReceived(1, '服务器已接收'),
  unRead(3, '未读'),
  readed(4, '已读'),
  withdraw(5, '已撤回'),
  sendFailed(-1, '发送失败');

  final int code;
  final String description;

  const XZLLMessageStatus(this.code, this.description);

  static XZLLMessageStatus fromCode(int code) {
    return XZLLMessageStatus.values.firstWhere(
      (status) => status.code == code,
      orElse: () => XZLLMessageStatus.unRead,
    );
  }

  String get desc => description;
}

/// IM消息模型
class XZLLIMMessage {
  /// 客户端消息ID（UUID）
  final String clientMsgId;

  /// 服务端消息ID（雪花算法）
  final String msgId;

  /// 发送人ID
  final String fromUserId;

  /// 接收人ID
  final String toUserId;

  /// 消息内容（文本消息为纯文本；其他类型为JSON字符串，结构参见 MsgContentDTO）
  final String content;

  /// 消息格式码（与后端 MsgFormatEnum 对齐：1=文本 2=语音 3=位置 4=图片 5=视频 6=文件 7=表情 8=链接 9=系统 10=撤回）
  final int type;

  /// 消息时间戳
  final DateTime timestamp;

  /// 消息状态
  final XZLLMessageStatus status;

  /// 会话ID
  final String chatId;

  /// 群组ID（仅群聊消息有值）
  final String? groupId;

  /// 被@的用户ID列表（群聊@消息）
  final List<String>? mentionedUserIds;

  /// 引用回复 - 原始消息ID
  final String? replyToMsgId;

  /// 引用回复 - 原始消息内容摘要
  final String? replyToContent;

  /// 引用回复 - 原始发送者用户ID
  final String? replyToUserId;

  /// 引用回复 - 原始发送者昵称
  final String? replyToNickname;

  /// 是否已收藏
  final bool isFavorite;

  /// 群消息已读人数（feat-group-read-count；仅群历史消息有值，C2C/实时消息为 null）
  final int? readCount;

  /// 发送者昵称/头像（群历史/推送消息携带，首帧直接渲染避免成员接口回来前闪烁）
  final String? fromNickname;
  final String? fromAvatar;

  XZLLIMMessage({
    required this.clientMsgId,
    required this.msgId,
    required this.fromUserId,
    required this.toUserId,
    required this.content,
    required this.type,
    required this.timestamp,
    required this.status,
    required this.chatId,
    this.groupId,
    this.mentionedUserIds,
    this.replyToMsgId,
    this.replyToContent,
    this.replyToUserId,
    this.replyToNickname,
    this.isFavorite = false,
    this.readCount,
    this.fromNickname,
    this.fromAvatar,
  });

  /// 获取消息类型枚举
  XZLLMessageType get messageType => XZLLMessageType.fromCode(type);

  /// 是否为发送方
  bool get isSender => fromUserId == toUserId;

  /// 获取会话列表展示用的内容预览
  String get contentPreview => XZLLMessageType.contentPreview(type, content);

  /// 复制消息并修改部分字段
  XZLLIMMessage copyWith({
    String? clientMsgId,
    String? msgId,
    String? fromUserId,
    String? toUserId,
    String? content,
    int? type,
    DateTime? timestamp,
    XZLLMessageStatus? status,
    String? chatId,
    String? groupId,
    List<String>? mentionedUserIds,
    String? replyToMsgId,
    String? replyToContent,
    String? replyToUserId,
    String? replyToNickname,
    bool? isFavorite,
    int? readCount,
    String? fromNickname,
    String? fromAvatar,
  }) {
    return XZLLIMMessage(
      clientMsgId: clientMsgId ?? this.clientMsgId,
      msgId: msgId ?? this.msgId,
      fromUserId: fromUserId ?? this.fromUserId,
      toUserId: toUserId ?? this.toUserId,
      content: content ?? this.content,
      type: type ?? this.type,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      chatId: chatId ?? this.chatId,
      groupId: groupId ?? this.groupId,
      mentionedUserIds: mentionedUserIds ?? this.mentionedUserIds,
      replyToMsgId: replyToMsgId ?? this.replyToMsgId,
      replyToContent: replyToContent ?? this.replyToContent,
      replyToUserId: replyToUserId ?? this.replyToUserId,
      replyToNickname: replyToNickname ?? this.replyToNickname,
      isFavorite: isFavorite ?? this.isFavorite,
      readCount: readCount ?? this.readCount,
      fromNickname: fromNickname ?? this.fromNickname,
      fromAvatar: fromAvatar ?? this.fromAvatar,
    );
  }

  @override
  String toString() {
    return 'XZLLIMMessage{clientMsgId: $clientMsgId, msgId: $msgId, fromUserId: $fromUserId, toUserId: $toUserId, type: $type, status: ${status.desc}, chatId: $chatId}';
  }

  /// 转换为JSON
  Map<String, dynamic> toJson() {
    return {
      'clientMsgId': clientMsgId,
      'msgId': msgId,
      'fromUserId': fromUserId,
      'toUserId': toUserId,
      'content': content,
      'type': type,
      'timestamp': timestamp.millisecondsSinceEpoch,
      'status': status.code,
      'chatId': chatId,
      if (groupId != null) 'groupId': groupId,
      if (mentionedUserIds != null) 'mentionedUserIds': mentionedUserIds,
      if (replyToMsgId != null) 'replyToMsgId': replyToMsgId,
      if (replyToContent != null) 'replyToContent': replyToContent,
      if (replyToUserId != null) 'replyToUserId': replyToUserId,
      if (replyToNickname != null) 'replyToNickname': replyToNickname,
      'isFavorite': isFavorite,
      if (readCount != null) 'readCount': readCount,
      if (fromNickname != null) 'fromNickname': fromNickname,
      if (fromAvatar != null) 'fromAvatar': fromAvatar,
    };
  }

  /// 从JSON创建
  factory XZLLIMMessage.fromJson(Map<String, dynamic> json) {
    return XZLLIMMessage(
      clientMsgId: json['clientMsgId'] as String,
      msgId: json['msgId'] as String,
      fromUserId: json['fromUserId'] as String,
      toUserId: json['toUserId'] as String,
      content: json['content'] as String,
      type: json['type'] as int,
      timestamp: DateTime.fromMillisecondsSinceEpoch(json['timestamp'] as int),
      status: XZLLMessageStatus.fromCode(json['status'] as int),
      chatId: json['chatId'] as String,
      groupId: json['groupId'] as String?,
      mentionedUserIds: (json['mentionedUserIds'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList(),
      replyToMsgId: json['replyToMsgId'] as String?,
      replyToContent: json['replyToContent'] as String?,
      replyToUserId: json['replyToUserId'] as String?,
      replyToNickname: json['replyToNickname'] as String?,
      isFavorite: json['isFavorite'] as bool? ?? false,
      readCount: json['readCount'] as int?,
      fromNickname: json['fromNickname'] as String?,
      fromAvatar: json['fromAvatar'] as String?,
    );
  }
}
