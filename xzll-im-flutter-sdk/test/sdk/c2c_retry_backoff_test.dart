import 'package:flutter_test/flutter_test.dart';

import '../fakes/sdk_test_harness.dart';

// 退避用真实 Timer（2/4/8s），fakeAsync 与 sqflite_ffi 兼容性差，故用真实等待。
const _c4 = '55555555-5555-5555-5555-555555555555';
const _c4c = '66666666-6666-6666-6666-666666666666';

void main() {
  late TestSandbox s;
  late List<int> statusLog;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
    statusLog = [];
    s.client.setMessageStatusListener((id, status, _, [code]) => statusLog.add(status));
  });

  test('C4b: 重连到写失败的 channel → 指数退避 3 次后标记 sendFailed(-1)', () async {
    // 1) 连上 → 断联 → 发送 → 入待发队列
    await s.connectAs('1001');
    await s.pump();
    s.client.disconnect();
    await s.pump();
    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c4);
    await s.pump();
    expect(s.client.pendingSendCount, 1);

    // 2) 重连到一个 sink.add 永远抛异常的 channel（模拟底层 WS 写失败）
    s.broker.autoAckOnSend = false;
    final badCh = s.broker.register('1001');
    badCh.throwOnAdd = true;
    await s.client.connect('1001', 'tok-1001', 'rt-1001',
        channelFactory: (url, headers, ping) => badCh);
    // connect 内 _flushPendingMessages → _executeRetrySend → _sendWsOnly 抛 → 退避重试

    // 3) 退避 4s+8s（首冲刷失败后 retryCount=1→4s，再 8s 达上限 3）→ _markMessageFailed
    await Future.delayed(const Duration(seconds: 13));
    await s.pump();

    expect(statusLog, contains(-1));
    expect(s.client.pendingSendCount, 0);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('C4a: 退避中途底层恢复 → 重试成功，消息补发并收到 ACK', () async {
    await s.connectAs('1001');
    await s.pump();
    s.client.disconnect();
    await s.pump();
    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c4);
    await s.pump();
    expect(s.client.pendingSendCount, 1);

    final badCh = s.broker.register('1001');
    badCh.throwOnAdd = true; // 先持续写失败
    await s.client.connect('1001', 'tok-1001', 'rt-1001',
        channelFactory: (url, headers, ping) => badCh);

    // 等第一次退避（~4s）写失败
    await Future.delayed(const Duration(seconds: 5));
    // 底层恢复 + broker 恢复 ACK
    badCh.throwOnAdd = false;
    s.broker.autoAckOnSend = true;

    // 等下一次退避（~8s）重试成功
    await Future.delayed(const Duration(seconds: 9));
    await s.pump();

    expect(s.client.pendingSendCount, 0);
    expect(statusLog, contains(1));
  }, timeout: const Timeout(Duration(seconds: 30)));

  // C4c: 在线首发送 sink.add 抛异常 → 复用离线重试基础设施：
  // 入待发队列 + 调度指数退避（2/4/8s），底层恢复后退避重试成功并收到 ACK。
  // 区别于 C4a/C4b：本用例首发送时已 isConnected=true（非离线入队），验证在线写失败也走自动重试。
  test('C4c: 在线首发送 sink.add 抛异常 → 入队 + 退避重试，底层恢复后重试成功收到 ACK', () async {
    await s.connectAs('1001');
    s.channelOf('1001').throwOnAdd = true; // 底层 WS 写失败
    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c4c);
    await s.pump();
    expect(s.client.pendingSendCount, 1); // 失败 → 入队（不立即 sendFailed）

    // 在第一次退避（~2s）触发前恢复底层写
    await Future.delayed(const Duration(seconds: 1));
    s.channelOf('1001').throwOnAdd = false;

    // 等第一次退避（~2s）重试 → broker autoAck → serverReceived(1)
    await Future.delayed(const Duration(seconds: 4));
    await s.pump();

    expect(s.client.pendingSendCount, 0);
    expect(statusLog, contains(1));
  }, timeout: const Timeout(Duration(seconds: 20)));
}
