// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'conversation.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Conversation _$ConversationFromJson(Map<String, dynamic> json) => Conversation(
  name: json['name'] as String,
  headImage: json['headImage'] as String,
  lastMessage: json['lastMessage'] as String?,
  timestamp: json['timestamp'] as String,
  userId: json['userId'] as String,
  unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
  targetUserId: json['targetUserId'] as String?,
  targetUserName: json['targetUserName'] as String?,
  targetUserAvatar: json['targetUserAvatar'] as String?,
  lastMsgFormat: (json['lastMsgFormat'] as num?)?.toInt(),
  lastMsgId: json['lastMsgId'] as String?,
  lastMsgTime: (json['lastMsgTime'] as num?)?.toInt(),
  chatId: json['chatId'] as String?,
  chatType: (json['chatType'] as num?)?.toInt(),
  groupId: json['groupId'] as String?,
  groupName: json['groupName'] as String?,
  groupAvatar: json['groupAvatar'] as String?,
  memberCount: (json['memberCount'] as num?)?.toInt(),
  lastMessageSenderName: json['lastMessageSenderName'] as String?,
  draft: json['draft'] as String? ?? '',
  isPinned: json['isPinned'] as bool? ?? false,
  isMuted: json['isMuted'] as bool? ?? false,
  atMeFlag: json['atMeFlag'] as bool? ?? false,
  jumpToMsgId: json['jumpToMsgId'] as String?,
  jumpToMessageRecord: json['jumpToMessageRecord'] == null
      ? null
      : ChatMessage.fromJson(
          json['jumpToMessageRecord'] as Map<String, dynamic>,
        ),
);

Map<String, dynamic> _$ConversationToJson(Conversation instance) =>
    <String, dynamic>{
      'name': instance.name,
      'headImage': instance.headImage,
      'lastMessage': instance.lastMessage,
      'timestamp': instance.timestamp,
      'userId': instance.userId,
      'unreadCount': instance.unreadCount,
      'targetUserId': instance.targetUserId,
      'targetUserName': instance.targetUserName,
      'targetUserAvatar': instance.targetUserAvatar,
      'lastMsgFormat': instance.lastMsgFormat,
      'lastMsgId': instance.lastMsgId,
      'lastMsgTime': instance.lastMsgTime,
      'chatId': instance.chatId,
      'chatType': instance.chatType,
      'groupId': instance.groupId,
      'groupName': instance.groupName,
      'groupAvatar': instance.groupAvatar,
      'memberCount': instance.memberCount,
      'lastMessageSenderName': instance.lastMessageSenderName,
      'draft': instance.draft,
      'isPinned': instance.isPinned,
      'isMuted': instance.isMuted,
      'atMeFlag': instance.atMeFlag,
      'jumpToMsgId': instance.jumpToMsgId,
      'jumpToMessageRecord': instance.jumpToMessageRecord,
    };
