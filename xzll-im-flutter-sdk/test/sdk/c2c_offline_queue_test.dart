import 'package:flutter_test/flutter_test.dart';

import '../fakes/sdk_test_harness.dart';

void main() {
  late TestSandbox s;
  late List<int> statusLog;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
    statusLog = [];
    s.client.setMessageStatusListener((id, status, _, [code]) => statusLog.add(status));
  });

  test('C2: 未连接时 sendTextMessage → 入待发队列，不发送', () async {
    await s.connectAs('1001'); // 先连上（初始化 DB）
    await s.pump();
    s.client.disconnect(); // 手动断开（不触发自动重连），DB 保留
    await s.pump();
    expect(s.client.isConnected, isFalse);

    await s.client.sendTextMessage('1002', 'hi');
    await s.pump();
    expect(s.client.pendingSendCount, 1);
    expect(s.channelOf('1001').sentCount, 0); // 未发送
  });

  test('C3: 重连后冲刷待发队列 → 消息补发成功', () async {
    await s.connectAs('1001');
    await s.pump();
    s.client.disconnect();
    await s.pump();
    await s.client.sendTextMessage('1002', 'hi');
    await s.pump();
    expect(s.client.pendingSendCount, 1);

    // 重连：connect 内 _flushPendingMessages 冲刷队列
    await s.connectAs('1001');
    await s.pump();
    expect(s.client.pendingSendCount, 0);
    expect(s.channelOf('1001').sentCount, 1); // 新 channel 发出
    expect(statusLog, contains(1)); // broker 回 ACK
  });
}
