import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

ChatMessage makeMessage({
  String clientMsgId = 'c1',
  String msgId = '',
  MessageStatus status = MessageStatus.sending,
  String chatId = '100-1-1001-1002',
  String toUserId = '1002',
  String fromUserId = '1001',
  String content = 'hi',
  int? readCount,
}) {
  return ChatMessage(
    clientMsgId: clientMsgId,
    msgId: msgId,
    content: content,
    fromUserId: fromUserId,
    toUserId: toUserId,
    type: 1,
    status: status,
    timestamp: DateTime.now(),
    chatId: chatId,
    readCount: readCount,
  );
}

Conversation c2cConversation() => Conversation(
      name: '',
      headImage: '',
      lastMessage: '',
      timestamp: '',
      userId: '1001',
      unreadCount: 0,
      targetUserId: '1002',
      chatId: '100-1-1001-1002',
      chatType: 1,
    );

Conversation groupConversation() => Conversation(
      name: '',
      headImage: '',
      lastMessage: '',
      timestamp: '',
      userId: '1001',
      unreadCount: 0,
      chatId: '100-2-9001',
      chatType: 2,
      groupId: '9001',
      groupName: 'g',
    );

User testUser() => User(id: '1001', userName: 'me');
