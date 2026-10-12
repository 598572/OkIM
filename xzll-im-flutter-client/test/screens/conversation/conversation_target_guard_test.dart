import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_target_guard.dart';

/// 走查7轮收尾：历史增量同步产生 fromUserId 为空的消息 → 幽灵会话混入
/// 列表（显示「未知用户」、点开报缺少目标信息）。入列表前必须拦截。
void main() {
  Conversation build({String? targetUserId, String? groupId}) => Conversation(
        name: 't',
        headImage: '',
        lastMessage: 'hi',
        timestamp: '',
        userId: '1001',
        unreadCount: 0,
        targetUserId: targetUserId,
        groupId: groupId,
      );

  test('单聊有对端 userId：放行', () {
    expect(hasOpenableTarget(build(targetUserId: '1002')), isTrue);
  });

  test('群聊有 groupId：放行', () {
    expect(hasOpenableTarget(build(groupId: '9001')), isTrue);
  });

  test('targetUserId 空串且无 groupId：拦截（幽灵会话）', () {
    expect(hasOpenableTarget(build(targetUserId: '')), isFalse);
  });

  test('targetUserId null 且 groupId null：拦截', () {
    expect(hasOpenableTarget(build()), isFalse);
  });
}
