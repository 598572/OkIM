import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/pending_message_locator.dart';

/// PP-083：异常后消息永久「发送中」。
///
/// 发送方法的 `catch` 原先只打日志 + toast、**不回写状态**，
/// 乐观插入的气泡 spinner 一直转，要重进会话才被 `_markStaleSendingAsFailed()` 纠正。
/// 本组用例钉住「catch 分支如何定位到那条消息」。
ChatMessage _m(String id, MessageStatus st) => ChatMessage(
  clientMsgId: id,
  msgId: '',
  content: 'x',
  fromUserId: '100',
  toUserId: '200',
  type: 1,
  status: st,
  timestamp: DateTime(2026, 9, 17),
  chatId: 'c2c_100_200',
);

void main() {
  test('空列表 → -1', () {
    expect(lastSendingMessageIndex([]), -1);
  });

  test('没有发送中的消息 → -1（不该误标失败的为失败）', () {
    final list = [
      _m('a', MessageStatus.serverReceived),
      _m('b', MessageStatus.fail),
    ];
    expect(lastSendingMessageIndex(list), -1);
  });

  test('只有一条发送中 → 返回它', () {
    final list = [
      _m('a', MessageStatus.serverReceived),
      _m('b', MessageStatus.sending),
    ];
    expect(lastSendingMessageIndex(list), 1);
  });

  test('多条发送中（历史遗留未回写）→ 返回**最近**那条', () {
    final list = [
      _m('a', MessageStatus.sending), // 历史遗留
      _m('b', MessageStatus.serverReceived),
      _m('c', MessageStatus.sending), // 本次尝试
    ];
    expect(
      lastSendingMessageIndex(list),
      2,
      reason: 'PP-083：本次尝试的是最新那条（isSending 守卫保证同时只有一条在途）',
    );
  });
}
