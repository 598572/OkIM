import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_settings_merge.dart';

/// PP-146 回归测试：本地消息较新时会话合并的身份字段保全。
///
/// 背景：会话列表首屏现在会先用本地库渲染（PP-139），本地会话对象随之进入合并。
/// 服务端 `lastChatList` 是 `targetUserId` 的**唯一来源**——服务端只 set otherUserId，
/// 单聊昵称头像完全靠客户端拿这个 id 去 `batchInfo` 批量补。
/// 若合并时把服务端的身份字段冲掉，补全函数会因 userIds 为空而整体跳过，
/// 表现为「单聊名字头像空白、群聊和通讯录正常」。
void main() {
  Conversation conv({
    String chatId = '100-1-146537663488-147982419968',
    String userId = '146537663488',
    String? targetUserId,
    String? targetUserName,
    String? targetUserAvatar,
    String? groupName,
    String? lastMessage = '',
    int? lastMsgTime,
    int unreadCount = 0,
    bool isPinned = false,
    bool isMuted = false,
    int? chatType,
  }) {
    return Conversation(
      chatId: chatId,
      name: '',
      headImage: '',
      lastMessage: lastMessage,
      timestamp: '',
      userId: userId,
      targetUserId: targetUserId,
      targetUserName: targetUserName,
      targetUserAvatar: targetUserAvatar,
      groupName: groupName,
      lastMsgTime: lastMsgTime,
      unreadCount: unreadCount,
      isPinned: isPinned,
      isMuted: isMuted,
      chatType: chatType,
    );
  }

  group('mergeLocalNewerConversation（本地消息较新）', () {
    test('保留服务端的 targetUserId —— 补全链路的唯一依据，丢了单聊就没昵称', () {
      final merged = mergeLocalNewerConversation(
        server: conv(targetUserId: '147982419968'),
        local: conv(targetUserId: null, lastMsgTime: 2000, lastMessage: '刚发的'),
      );
      expect(
        merged.targetUserId,
        '147982419968',
        reason: '本地对象缺 targetUserId，必须沿用服务端的，否则 batchInfo 补全整体跳过',
      );
    });

    test('保留服务端的昵称与头像', () {
      final merged = mergeLocalNewerConversation(
        server: conv(
          targetUserId: '147982419968',
          targetUserName: '账号007',
          targetUserAvatar: 'http://host/a.jpg',
        ),
        local: conv(lastMsgTime: 2000),
      );
      expect(merged.targetUserName, '账号007');
      expect(merged.targetUserAvatar, 'http://host/a.jpg');
    });

    test('保留服务端的群名（群聊同样受益）', () {
      final merged = mergeLocalNewerConversation(
        server: conv(
          chatId: '100-2-2092110519264743424',
          groupName: '测试群聊008',
          chatType: 2,
        ),
        local: conv(chatId: '100-2-2092110519264743424', lastMsgTime: 2000),
      );
      expect(merged.groupName, '测试群聊008');
      expect(merged.chatType, 2);
    });

    test('消息体与时间取本地（原有语义不能丢）', () {
      final merged = mergeLocalNewerConversation(
        server: conv(
          targetUserId: '147982419968',
          lastMessage: '旧消息',
          lastMsgTime: 1000,
          unreadCount: 3,
        ),
        local: conv(lastMessage: '刚发的', lastMsgTime: 2000, unreadCount: 0),
      );
      expect(merged.lastMessage, '刚发的');
      expect(merged.lastMsgTime, 2000);
      expect(merged.unreadCount, 0);
    });

    test('服务端身份字段为空时回落到本地，不因保全而丢数据', () {
      final merged = mergeLocalNewerConversation(
        server: conv(targetUserId: null, targetUserName: null),
        local: conv(
          targetUserId: '147982419968',
          targetUserName: '本地兜底名',
          lastMsgTime: 2000,
        ),
      );
      expect(merged.targetUserId, '147982419968');
      expect(merged.targetUserName, '本地兜底名');
    });

    test('置顶/免打扰仍按 OR 合并（沿用既有口径）', () {
      final merged = mergeLocalNewerConversation(
        server: conv(targetUserId: 'x', isMuted: true),
        local: conv(lastMsgTime: 2000, isPinned: true),
      );
      expect(merged.isPinned, isTrue);
      expect(merged.isMuted, isTrue);
    });
  });
}
