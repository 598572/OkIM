import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/src/models/xzll_im_message.dart';

/// feat-group-read-count：XZLLIMMessage.readCount 字段（群消息已读人数）。
/// 对应 spec「群消息已读人数可查询」——SDK 模型层。
void main() {
  group('XZLLIMMessage.readCount', () {
    test('fromJson 解析 readCount', () {
      final msg = XZLLIMMessage.fromJson({
        'clientMsgId': 'c1',
        'msgId': '100',
        'fromUserId': 'u1',
        'toUserId': 'g1',
        'content': 'hi',
        'type': 1,
        'timestamp': 1700000000000,
        'status': 1,
        'chatId': '100-2-g1',
        'readCount': 3,
      });
      expect(msg.readCount, 3);
    });

    test('fromJson 无 readCount 时为 null（C2C/实时消息）', () {
      final msg = XZLLIMMessage.fromJson({
        'clientMsgId': 'c1',
        'msgId': '100',
        'fromUserId': 'u1',
        'toUserId': 'u2',
        'content': 'hi',
        'type': 1,
        'timestamp': 1700000000000,
        'status': 1,
        'chatId': '100-1-1-2',
      });
      expect(msg.readCount, isNull);
    });

    test('copyWith 保留 readCount', () {
      final msg = XZLLIMMessage(
        clientMsgId: 'c1',
        msgId: '100',
        fromUserId: 'u1',
        toUserId: 'g1',
        content: 'hi',
        type: 1,
        timestamp: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        status: XZLLMessageStatus.serverReceived,
        chatId: '100-2-g1',
        readCount: 3,
      );
      final updated = msg.copyWith(status: XZLLMessageStatus.readed);
      expect(updated.readCount, 3);
      expect(updated.status, XZLLMessageStatus.readed);
    });
  });
}
