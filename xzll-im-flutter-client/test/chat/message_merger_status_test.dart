import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_merger.dart';

/// fix-c2c-read-flaky：MessageMerger 合并时 status 只升不降。
/// 修复前 `status: newMessage.status` 无条件覆盖：重进会话拉到的服务端历史
/// 若 msgStatus=3（H1 修复前 Mongo 恒为 3），会把本地已读(4) 降回未读(3)，
/// 正是「再次重进会话大批消息又变成未读」的客户端根因之一。
/// 语义与 SDK _mergeMessageRow 的「status 只升不降」一致。
void main() {
  ChatMessage _msg(MessageStatus status, MessageWithdrawStatus withdraw) {
    return ChatMessage(
      clientMsgId: 'c1',
      msgId: '10',
      content: 'hi',
      fromUserId: '1001',
      toUserId: '1002',
      type: 1,
      status: status,
      withdrawStatus: withdraw,
      timestamp: DateTime(2026, 8, 19, 12, 0),
      chatId: '100-1-1001-1002',
    );
  }

  group('mergeMessage status 单调守卫', () {
    test('已读(4) 不被服务端历史未读(3) 降级', () {
      final localRead = _msg(MessageStatus.readed, MessageWithdrawStatus.no);
      final serverUnread = _msg(MessageStatus.unRead, MessageWithdrawStatus.no);
      final merged = MessageMerger.mergeMessage(localRead, serverUnread);
      expect(merged.status, MessageStatus.readed,
          reason: '本地已读不能被历史未读覆盖');
    });

    test('未读(3) → 已读(4) 正常升级', () {
      final localUnread = _msg(MessageStatus.unRead, MessageWithdrawStatus.no);
      final serverRead = _msg(MessageStatus.readed, MessageWithdrawStatus.no);
      final merged = MessageMerger.mergeMessage(localUnread, serverRead);
      expect(merged.status, MessageStatus.readed);
    });

    test('撤回(5) 不被历史未读(3) 降级', () {
      final localWithdraw = _msg(MessageStatus.withdraw, MessageWithdrawStatus.yes);
      final serverUnread = _msg(MessageStatus.unRead, MessageWithdrawStatus.no);
      final merged = MessageMerger.mergeMessage(localWithdraw, serverUnread);
      expect(merged.status, MessageStatus.withdraw);
      expect(merged.withdrawStatus, MessageWithdrawStatus.yes,
          reason: '已撤回状态不能被历史行回退');
    });

    test('发送失败(-1) 被服务端 ACK(1) 恢复（只升不降兼容失败态）', () {
      final localFail = _msg(MessageStatus.fail, MessageWithdrawStatus.no);
      final serverAck = _msg(MessageStatus.serverReceived, MessageWithdrawStatus.no);
      final merged = MessageMerger.mergeMessage(localFail, serverAck);
      expect(merged.status, MessageStatus.serverReceived);
    });
  });

  group('shouldApplyNewStatus 决策函数', () {
    test('DB 落库 fail(-1) 覆盖内存 sending(0)：失败不被转圈掩盖', () {
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.sending, MessageStatus.fail),
        isTrue,
        reason: '失败态必须能覆盖发送中，否则 DB 的 fail 被 merge 掩盖',
      );
    });

    test('fail(-1) 不覆盖已读(4)/撤回(5) 终态', () {
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.readed, MessageStatus.fail),
        isFalse,
      );
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.withdraw, MessageStatus.fail),
        isFalse,
      );
    });

    test('已读(4) 不被迟到 ACK(1)/送达(3) 降级', () {
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.readed, MessageStatus.serverReceived),
        isFalse,
      );
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.readed, MessageStatus.unRead),
        isFalse,
      );
    });

    test('撤回(5) 是终态：只能被更高 code 覆盖', () {
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.withdraw, MessageStatus.readed),
        isFalse,
      );
    });

    test('未达终态正常升级：sending→serverReceived→unRead→readed', () {
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.sending, MessageStatus.serverReceived),
        isTrue,
      );
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.serverReceived, MessageStatus.unRead),
        isTrue,
      );
      expect(
        MessageMerger.shouldApplyNewStatus(
            MessageStatus.unRead, MessageStatus.readed),
        isTrue,
      );
    });
  });
}
