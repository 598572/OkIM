import 'package:json_annotation/json_annotation.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

part 'chat_message.g.dart';

/// 消息模型（双轨制：clientMsgId + serverMsgId）
@JsonSerializable()
class ChatMessage {
  final String clientMsgId; // 客户端消息ID（UUID，客户端生成，用于去重和关联）
  final String msgId; // 服务端消息ID（雪花算法，服务端生成，用于存储和排序）
  final String content;
  final String fromUserId;
  final String toUserId;
  final int type; // 消息格式（1:文本,2:图片,3:语音等）
  final MessageStatus status;
  @JsonKey(defaultValue: DateTime.timestamp)
  final DateTime timestamp;
  final MessageWithdrawStatus withdrawStatus;
  final String chatId; // 会话ID
  final String? replyToMsgId;   // 引用回复 - 原始消息ID
  final String? replyToContent; // 引用回复 - 原始消息内容摘要
  final String? replyToUser;    // 引用回复 - 原始发送者昵称
  final int? readCount; // 群消息已读人数（feat-group-read-count）
  final String? fromNickname; // 发送者昵称（群历史携带，首帧渲染避免闪烁）

  /// CH7W-069：群@用户ID列表（SDK push 透传，非序列化字段——服务端会话
  /// 接口不下发；仅用于收到消息时即时置位 [有人@我] 列表提示）
  final List<String>? mentionedUserIds;
  final String? fromAvatar; // 发送者头像（群历史携带）

  ChatMessage({
    required this.clientMsgId,
    required this.msgId,
    required this.content,
    required this.fromUserId,
    required this.toUserId,
    required this.type,
    this.status = MessageStatus.sending, // 默认为发送中状态
    required this.timestamp,
    this.withdrawStatus = MessageWithdrawStatus.no,
    required this.chatId,
    this.replyToMsgId,
    this.replyToContent,
    this.replyToUser,
    this.mentionedUserIds,
    this.readCount,
    this.fromNickname,
    this.fromAvatar,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) => _$ChatMessageFromJson(json);

  Map<String, dynamic> toJson() => _$ChatMessageToJson(this);

  // 添加copyWith方法
  ChatMessage copyWith({
    String? clientMsgId,
    String? msgId,
    String? content,
    String? fromUserId,
    String? toUserId,
    int? type,
    MessageStatus? status,
    DateTime? timestamp,
    MessageWithdrawStatus? withdrawStatus,
    String? chatId,
    String? replyToMsgId,
    String? replyToContent,
    String? replyToUser,
    int? readCount,
    String? fromNickname,
    String? fromAvatar,
  }) {
    return ChatMessage(
      clientMsgId: clientMsgId ?? this.clientMsgId,
      msgId: msgId ?? this.msgId,
      content: content ?? this.content,
      fromUserId: fromUserId ?? this.fromUserId,
      toUserId: toUserId ?? this.toUserId,
      type: type ?? this.type,
      status: status ?? this.status,
      timestamp: timestamp ?? this.timestamp,
      withdrawStatus: withdrawStatus ?? this.withdrawStatus,
      chatId: chatId ?? this.chatId,
      replyToMsgId: replyToMsgId ?? this.replyToMsgId,
      replyToContent: replyToContent ?? this.replyToContent,
      replyToUser: replyToUser ?? this.replyToUser,
      readCount: readCount ?? this.readCount,
      fromNickname: fromNickname ?? this.fromNickname,
      fromAvatar: fromAvatar ?? this.fromAvatar,
    );
  }
}
