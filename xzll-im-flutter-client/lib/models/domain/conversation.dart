// 会话模型
import 'package:json_annotation/json_annotation.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';

part 'conversation.g.dart';

@JsonSerializable()
class Conversation {
  final String name;
  final String headImage;
  final String? lastMessage;
  final String timestamp;
  final String userId;
  @JsonKey(defaultValue: 0)
  final int unreadCount;
  final String? targetUserId; // 对方用户ID
  final String? targetUserName; // 对方用户名
  final String? targetUserAvatar; // 对方头像
  final int? lastMsgFormat; // 最后消息格式 (1:文本, 2:图片, 3:语音等，对应MsgFormat)
  final String? lastMsgId; // 最后消息ID
  final int? lastMsgTime; // 最后消息时间戳
  final String? chatId; // 会话ID（从服务端返回）

  // ==================== 群聊相关字段 ====================
  final int? chatType; // 聊天类型 (1: C2C私聊, 2: 群聊)
  final String? groupId; // 群组ID
  final String? groupName; // 群组名称
  final String? groupAvatar; // 群组头像
  final int? memberCount; // 群成员数量
  final String? lastMessageSenderName; // 群聊最后一条消息的发送者名称

  // ==================== 草稿/置顶/免打扰 ====================
  @JsonKey(defaultValue: '')
  final String? draft; // 草稿内容
  @JsonKey(defaultValue: false)
  final bool isPinned; // 是否置顶
  @JsonKey(defaultValue: false)
  final bool isMuted; // 是否免打扰

  /// CH7W-069：[有人@我] 标记——SDK DB conversations.atMe 的视图映射
  /// （被@/@所有人置位，标已读清零；服务端接口不下发，客户端从 SDK 对齐）
  @JsonKey(defaultValue: false)
  final bool atMeFlag;

  /// 进入聊天后定位高亮的消息 ID（收藏跳转来源用；一次性，
  /// ChatLogic 加载完历史消息消费后置 null 防重复跳）
  String? jumpToMsgId;

  /// 收藏跳转携带的目标消息副本（不序列化）：服务端历史锚点分页
  /// 只返回锚点前/后的消息，不含锚点本身；本地未命中时用它并入列表定位。
  ChatMessage? jumpToMessageRecord;

  Conversation({
    required this.name,
    required this.headImage,
    required this.lastMessage,
    required this.timestamp,
    required this.userId,
    required this.unreadCount,
    this.targetUserId,
    this.targetUserName,
    this.targetUserAvatar,
    this.lastMsgFormat,
    this.lastMsgId,
    this.lastMsgTime,
    this.chatId,
    this.chatType,
    this.groupId,
    this.groupName,
    this.groupAvatar,
    this.memberCount,
    this.lastMessageSenderName,
    this.draft,
    this.isPinned = false,
    this.isMuted = false,
    this.atMeFlag = false,
    this.jumpToMsgId,
    this.jumpToMessageRecord,
  });

  factory Conversation.fromJson(Map<String, dynamic> json) => _$ConversationFromJson(json);

  Map<String, dynamic> toJson() => _$ConversationToJson(this);

  // 添加copyWith方法
  Conversation copyWith({
    String? name,
    String? headImage,
    String? lastMessage,
    String? timestamp,
    String? userId,
    int? unreadCount,
    String? targetUserId,
    String? targetUserName,
    String? targetUserAvatar,
    int? lastMsgFormat,
    String? lastMsgId,
    int? lastMsgTime,
    String? chatId,
    int? chatType,
    String? groupId,
    String? groupName,
    String? groupAvatar,
    int? memberCount,
    String? lastMessageSenderName,
    String? draft,
    bool? isPinned,
    bool? isMuted,
    bool? atMeFlag,
  }) {
    final copy = Conversation(
      name: name ?? this.name,
      headImage: headImage ?? this.headImage,
      lastMessage: lastMessage ?? this.lastMessage,
      timestamp: timestamp ?? this.timestamp,
      userId: userId ?? this.userId,
      unreadCount: unreadCount ?? this.unreadCount,
      targetUserId: targetUserId ?? this.targetUserId,
      targetUserName: targetUserName ?? this.targetUserName,
      targetUserAvatar: targetUserAvatar ?? this.targetUserAvatar,
      lastMsgFormat: lastMsgFormat ?? this.lastMsgFormat,
      lastMsgId: lastMsgId ?? this.lastMsgId,
      lastMsgTime: lastMsgTime ?? this.lastMsgTime,
      chatId: chatId ?? this.chatId,
      chatType: chatType ?? this.chatType,
      groupId: groupId ?? this.groupId,
      groupName: groupName ?? this.groupName,
      groupAvatar: groupAvatar ?? this.groupAvatar,
      memberCount: memberCount ?? this.memberCount,
      lastMessageSenderName: lastMessageSenderName ?? this.lastMessageSenderName,
      draft: draft ?? this.draft,
      isPinned: isPinned ?? this.isPinned,
      isMuted: isMuted ?? this.isMuted,
      atMeFlag: atMeFlag ?? this.atMeFlag,
    );
    // 走查8轮实锤：jumpToMsgId/jumpToMessageRecord 是非构造字段，此前 copyWith
    // 静默丢弃——群成员加载的 copyWith(memberCount:) 与 initMessagesAndSync
    // 消费 jumpId 竞态，群聊收藏跳转「偶尔失败」根因。必须透传。
    copy.jumpToMsgId = jumpToMsgId;
    copy.jumpToMessageRecord = jumpToMessageRecord;
    return copy;
  }
}
