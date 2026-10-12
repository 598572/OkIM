import 'package:flutter_test/flutter_test.dart';

import '../fakes/sdk_test_harness.dart';

void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('smoke: 发送单聊消息，broker 自动回 ACK，状态推进到 serverReceived', () async {
    final statusLog = <int>[];
    s.client.setMessageStatusListener((id, status, _, [code]) => statusLog.add(status));

    await s.connectAs('1001');
    await s.client.sendTextMessage('1002', 'hi');
    await s.pump();

    // client 发出 1 帧（C2C_SEND），broker 同步收到
    expect(s.channelOf('1001').sentCount, 1);
    // broker 回 C2C_ACK(status=1) → _handleAckMessage → statusListener 收到 serverReceived
    expect(statusLog, contains(1));
    // 成功 ACK 后消息出队
    expect(s.client.pendingSendCount, 0);
  });
}
