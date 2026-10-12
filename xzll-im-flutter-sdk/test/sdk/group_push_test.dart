import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('G4: A 群发 → 其他在线成员各收到 GROUP_MSG_PUSH', () async {
    s.broker.addGroup('9001', ['1001', '1002', '1003']);
    final chanB = s.broker.register('1002');
    final chanC = s.broker.register('1003');
    await s.connectAs('1001');
    await s.client.sendGroupTextMessage('9001', 'hello');
    await s.pump();

    for (final ch in [chanB, chanC]) {
      expect(ch.receivedFrames, isNotEmpty);
      final resp = ImProtoResponse.fromBuffer(ch.receivedFrames.last);
      expect(resp.type, MsgType.GROUP_MSG_PUSH);
    }
  });

  test('G5: 同 msgId 群推两次 → messageListener 只命中 1 次（DB merge）', () async {
    await s.connectAs('1001');
    final msgIds = <String>[];
    s.client.setMessageListener((m) => msgIds.add(m.msgId));

    s.broker.emit('1001', groupPush(msgId: '7001', from: '1002', groupId: '9001', content: 'hi'));
    await s.pump();
    expect(msgIds.length, 1);

    // 第二次：内存命中但仍走 DB merge，isNewMessage=false → 不回调 listener
    s.broker.emit('1001', groupPush(msgId: '7001', from: '1002', groupId: '9001', content: 'hi'));
    await s.pump();
    expect(msgIds.length, 1);
  });

  test('G6: 收到群推送 → 消息状态为 unRead(3)', () async {
    await s.connectAs('1001');
    final statuses = <int>[];
    s.client.setMessageListener((m) => statuses.add(m.status.code));

    s.broker.emit('1001', groupPush(msgId: '8001', from: '1002', groupId: '9001', content: 'hi'));
    await s.pump();
    expect(statuses, contains(3)); // unRead
  });

  test('G7: 群已读回执推送 → readReceiptListener 触发', () async {
    final receipts = <String>[];
    s.client.setReadReceiptListener((chatId, fromUserId, lastReadMsgId, chatType) {
      receipts.add(lastReadMsgId);
    });
    await s.connectAs('1001');
    s.broker.emit('1001', groupPush(msgId: '9100', from: '1002', groupId: '9001', content: 'hi'));
    await s.pump();

    s.client.dispatchRaw(
        readReceiptPush(from: '1002', to: '1001', lastReadMsgId: '9100', chatType: 2));
    await s.pump();
    expect(receipts, contains('9100'));
  });
}
