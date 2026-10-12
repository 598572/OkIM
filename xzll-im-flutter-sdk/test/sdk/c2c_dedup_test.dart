import 'package:flutter_test/flutter_test.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

const _pushCmid = '44444444-4444-4444-4444-444444444444';

void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('C8: 同 msgId 推送两次 → messageListener 只命中 1 次（内存去重）', () async {
    await s.connectAs('1001');
    final msgIds = <String>[];
    s.client.setMessageListener((m) => msgIds.add(m.msgId));

    s.broker.emit(
      '1001',
      c2cPush(msgId: '5001', from: '1002', to: '1001', content: 'hi', clientMsgId: _pushCmid),
    );
    await s.pump();
    expect(msgIds.length, 1);

    // 第二次推同一 msgId → _isDuplicateMessage 命中，不回调 listener
    s.broker.emit(
      '1001',
      c2cPush(msgId: '5001', from: '1002', to: '1001', content: 'hi', clientMsgId: _pushCmid),
    );
    await s.pump();
    expect(msgIds.length, 1);
    expect(s.client.messageCacheContains(msgId: '5001'), isTrue);
  });
}
