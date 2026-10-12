import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_diff.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/local_conversation_mapper.dart';

/// 走查反馈（微信式体验）两组契约：
/// 1. v12 昵称/头像落盘 → 冷启动首帧即完整形态（不再裸 userId+占位头像）；
/// 2. 服务端数据回来走静默 diff 合并——内容没变的行保持同一实例不重绘，
///    只动真变化的行，杜绝整列表头像/顺序跳一遍。
void main() {
  group('localRowToConversation（v12 展示信息落盘）', () {
    test('单聊行映射 targetUserName/targetUserAvatar', () {
      final c = localRowToConversation({
        'chatId': '100-1-u1-u2',
        'targetUserId': 'u2',
        'chatType': 1,
        'lastMessage': '在吗',
        'targetUserName': '小明',
        'targetUserAvatar': 'http://a/x.png',
      }, currentUserId: 'u1');

      expect(c, isNotNull);
      expect(c!.targetUserName, '小明');
      expect(c.targetUserAvatar, 'http://a/x.png');
      expect(c.name, '小明', reason: '单聊无群名时展示名用落盘昵称');
      expect(c.headImage, 'http://a/x.png');
    });

    test('群聊行仍用群名做展示名，昵称列不顶掉群名', () {
      final c = localRowToConversation({
        'chatId': '100-2-g1',
        'chatType': 2,
        'groupId': 'g1',
        'groupName': '回归测试验收',
        'targetUserName': '不应出现',
        'lastMessage': '提交',
      }, currentUserId: 'u1');

      expect(c!.name, '回归测试验收');
      expect(c.targetUserName, '不应出现', reason: '字段照常带出，展示由视图层取舍');
    });
  });

  group('diffMergeConversations（静默合并）', () {
    Conversation conv(
      String chatId, {
      int unread = 0,
      String last = 'hi',
      String? avatar,
    }) {
      return Conversation(
        name: chatId,
        headImage: avatar ?? '',
        lastMessage: last,
        timestamp: '1758000000000',
        userId: 'me',
        unreadCount: unread,
        chatId: chatId,
        targetUserId: chatId,
      );
    }

    test('内容没变的行保持同一实例（不重绘，头像不闪）', () {
      final a = conv('c1');
      final b = conv('c2');
      final merged = diffMergeConversations([a, b], [conv('c1'), conv('c2')]);
      expect(merged[0], same(a), reason: '未变化的行必须复用旧实例');
      expect(merged[1], same(b));
    });

    test('内容变化的行替换为新实例', () {
      final a = conv('c1', unread: 0);
      final merged = diffMergeConversations([a], [conv('c1', unread: 3)]);
      expect(merged[0], isNot(same(a)));
      expect(merged[0].unreadCount, 3);
    });

    test('新会话追加', () {
      final a = conv('c1');
      final merged = diffMergeConversations([a], [a, conv('c2')]);
      expect(merged.length, 2);
      expect(merged.any((c) => c.chatId == 'c2'), isTrue);
    });

    test('裸 ID 占位名不让位：incoming 裸名 + current 真名 → 继承真名', () {
      // enrich 偶发失败时服务端行的昵称是「暂时用ID」占位，
      // 本地落盘的真名/头像必须保留（微信式体验的兜底）
      final current = Conversation(
        name: '小明',
        headImage: 'http://a/x.png',
        lastMessage: '在吗',
        timestamp: '1758000000000',
        userId: 'me',
        unreadCount: 1,
        chatId: 'c1',
        targetUserId: 'u2',
        targetUserName: '小明',
        targetUserAvatar: 'http://a/x.png',
      );
      final incomingBare = Conversation(
        name: 'u2',
        headImage: '',
        lastMessage: '在吗',
        timestamp: '1758000000001',
        userId: 'me',
        unreadCount: 1,
        chatId: 'c1',
        targetUserId: 'u2',
        targetUserName: 'u2', // 服务端占位
      );
      final merged = diffMergeConversations([current], [incomingBare]);
      expect(merged[0].targetUserName, '小明', reason: '真名不得被裸 ID 打回');
      expect(merged[0].targetUserAvatar, 'http://a/x.png');
    });

    test('时间单位归一：秒(本地)与毫秒(服务端)可比较，毫秒新者胜', () {
      // 本地秒级 1791528748 vs 服务端毫秒 1791528750000（晚 1.5 秒）
      final localSec = Conversation(
        name: 'c1',
        headImage: '',
        lastMessage: '本地',
        timestamp: '1791528748',
        userId: 'me',
        unreadCount: 0,
        chatId: 'c1',
        lastMsgTime: 1791528748,
      );
      final serverMs = Conversation(
        name: 'c1',
        headImage: '',
        lastMessage: '服务端',
        timestamp: '1791528750000',
        userId: 'me',
        unreadCount: 2,
        chatId: 'c1',
        lastMsgTime: 1791528750000,
      );
      final merged = diffMergeConversations([localSec], [serverMs]);
      expect(merged[0].lastMessage, '服务端', reason: '归一后毫秒更新的服务端行胜出');
    });

    test('incoming 没有的行保留（分页语义：本页不含≠已删除）', () {
      final a = conv('c1');
      final b = conv('c2');
      final merged = diffMergeConversations([a, b], [conv('c1', unread: 2)]);
      expect(merged.length, 2);
      expect(merged.any((c) => c.chatId == 'c2'), isTrue);
    });
  });
}
