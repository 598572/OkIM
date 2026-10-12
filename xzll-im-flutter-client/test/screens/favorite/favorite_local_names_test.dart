import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_message_mapper.dart';

/// 走查7轮收尾：conversation_service 构造群会话 name='未知用户'（群聊
/// targetUserId 恒 null 的兜底值）、c2c name=裸 userId——直接取 c.name 会把
/// 「未知用户」/裸 ID 写进收藏来源名。群取 groupName、c2c 取 targetUserName，
/// 兜底值过滤掉留给批量接口补齐。
void main() {
  Conversation build({
    String? groupId,
    String? groupName,
    String? targetUserId,
    String? targetUserName,
    String name = '未知用户',
    int chatType = 1,
  }) =>
      Conversation(
        name: name,
        headImage: '',
        lastMessage: '',
        timestamp: '',
        userId: '1001',
        unreadCount: 0,
        targetUserId: targetUserId,
        targetUserName: targetUserName,
        chatType: chatType,
        groupId: groupId,
        groupName: groupName,
      );

  test('群会话取 groupName，忽略 c.name 的未知用户', () {
    final names = favoriteLocalConversationNames([
      build(
        groupId: '9001',
        groupName: '测试群聊01就',
        chatType: 2,
        name: '未知用户',
      ),
    ]);
    expect(names, {'9001': '测试群聊01就'});
  });

  test('c2c 取 targetUserName，裸 ID（等于 key）被过滤', () {
    final names = favoriteLocalConversationNames([
      build(targetUserId: '146537937920', targetUserName: '146537937920'),
      build(targetUserId: '1002', targetUserName: 'xzll测试账号001'),
    ]);
    expect(names, {'1002': 'xzll测试账号001'});
  });

  test('groupName 为未知用户兜底值时过滤', () {
    final names = favoriteLocalConversationNames([
      build(groupId: '9002', groupName: '未知用户', chatType: 2),
    ]);
    expect(names, isEmpty);
  });

  test('无 key（targetUserId/groupId 均 null）跳过', () {
    expect(favoriteLocalConversationNames([build()]), isEmpty);
  });
}
