import 'package:flutter_test/flutter_test.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

// 固定用 uuid（sendTextMessage 的 clientMsgId 经 uuidStringToBytes 编码，必须是合法 uuid 格式）
const _c5 = '11111111-1111-1111-1111-111111111111';
const _c7 = '22222222-2222-2222-2222-222222222222';
const _c9 = '33333333-3333-3333-3333-333333333333';

void main() {
  late TestSandbox s;
  late List<int> statusLog;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
    statusLog = [];
    s.client.setMessageStatusListener((id, status, _, [code]) => statusLog.add(status));
  });

  test('C1: 单聊发送成功 → statusLog 含 serverReceived(1)，发 1 帧，消息出队', () async {
    await s.connectAs('1001');
    await s.client.sendTextMessage('1002', 'hi');
    await s.pump();
    expect(s.channelOf('1001').sentCount, 1);
    expect(statusLog, contains(1));
    expect(s.client.pendingSendCount, 0);
  });

  // C5: 在线首发送 sink.add 抛异常 → 复用离线重试基础设施：入待发队列 + 调度退避重试，
  // 不再直接 sendFailed(-1)。退避/重试/终态由 c2c_retry_backoff_test 的 C4c 覆盖。
  test('C5: 首次发送底层 WS 写失败 → 进入重试队列，不立即 sendFailed(-1)', () async {
    await s.connectAs('1001');
    s.channelOf('1001').throwOnAdd = true;
    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c5);
    await s.pump();
    expect(s.client.pendingSendCount, 1); // 失败入队，等自动重试
    expect(statusLog, isNot(contains(-1))); // 不立即标失败
  });

  test('C6: 服务端不回 ACK → 消息永久停在 sending，不失败不重发（无应用层 ACK 超时）', () async {
    s.broker.autoAckOnSend = false;
    await s.connectAs('1001');
    await s.client.sendTextMessage('1002', 'hi');
    await s.pump();
    expect(s.channelOf('1001').sentCount, 1);
    expect(s.client.pendingSendCount, 0);
    expect(statusLog, isNot(contains(-1)));
    expect(statusLog, isEmpty); // 无 ACK，状态不推进
  });

  // C7: throwOnAdd 不再立即产生 sendFailed（改入队重试，见 C5），
  // 故用 updateMessageStatus 手动置失败态来验证 resendMessage 的恢复能力。
  test('C7: 失败消息 resendMessage 重发成功 → statusLog 再现 serverReceived', () async {
    await s.connectAs('1001');
    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c7);
    await s.pump();
    expect(statusLog, contains(1)); // 先成功发出

    // 模拟历史失败消息：手动置为 sendFailed(-1)
    await s.client.updateMessageStatus(_c7, -1);
    statusLog.clear();

    // resendMessage 重发恢复
    await s.client.resendMessage(_c7);
    await s.pump();
    expect(statusLog, contains(1));
  });

  test('C9: 重复 ACK 不使状态回退（幂等）', () async {
    await s.connectAs('1001');
    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c9);
    await s.pump();
    expect(statusLog, contains(1));

    // 手动再注入同一条 ACK（同 clientMsgId + status=1）
    s.broker.emit('1001', c2cAck(clientMsgId: _c9, status: 1, msgId: '1000'));
    await s.pump();
    expect(statusLog.last, 1); // 仍为 1，不回退、不报错
  });

  test('C10: autoDeliveryAck → 发送方收到送达 ACK(status=3)', () async {
    s.broker.autoDeliveryAck = true;
    await s.connectAs('1001');
    await s.client.sendTextMessage('1002', 'hi');
    await s.pump();
    expect(statusLog, contains(3));
  });
}
