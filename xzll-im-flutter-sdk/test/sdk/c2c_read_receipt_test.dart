import 'package:flutter_test/flutter_test.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

const _c11cmid = '66666666-6666-6666-6666-666666666666';

void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('C11: 已读回执推送 → readReceiptListener 触发', () async {
    final receipts = <String>[];
    s.client.setReadReceiptListener((chatId, fromUserId, lastReadMsgId, chatType) {
      receipts.add(lastReadMsgId);
    });

    await s.connectAs('1001');
    // 先让 A 收到一条消息（msgId 6001），入 DB（unRead）
    s.broker.emit('1001',
        c2cPush(msgId: '6001', from: '1002', to: '1001', content: 'hi', clientMsgId: _c11cmid));
    await s.pump();

    // 对方（1002）发来已读回执：读到 6001 → _handleReadReceiptPush → _updateMessageReadStatus
    s.client.dispatchRaw(
        readReceiptPush(from: '1002', to: '1001', lastReadMsgId: '6001', chatType: 1));
    await s.pump();

    expect(receipts, contains('6001'));
  });
}
