import 'package:flutter_test/flutter_test.dart';

import '../fakes/proto_frames.dart';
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

  test('G1: 群发成功 → statusLog 含 serverReceived(1)，不关联 msgId', () async {
    s.broker.addGroup('9001', ['1001', '1002']);
    await s.connectAs('1001');
    await s.client.sendGroupTextMessage('9001', 'hi');
    await s.pump();
    // broker 回 groupSendAck(code=1) → _handleGroupSendAck 批量翻 sending→serverReceived
    expect(s.channelOf('1001').sentCount, 1);
    expect(statusLog, contains(1));
  });

  test('G2: 群发失败（code=0）→ sendFailed(-1)', () async {
    s.broker.autoAckOnSend = false; // 不自动回 ACK
    s.broker.addGroup('9001', ['1001']);
    await s.connectAs('1001');
    await s.client.sendGroupTextMessage('9001', 'hi');
    await s.pump();
    // 手动回失败 ACK
    s.broker.emit('1001', groupSendAck(code: 0));
    await s.pump();
    expect(statusLog, contains(-1));
  });

  test('G4: 群发被禁言（code=-5）→ sendFailed(-1) 且业务码 -5 透传到回调', () async {
    // feat-group-permissions：服务端对被禁言用户回 GROUP_SEND code=-5(MUTED)。
    // SDK 仍翻译为 sendFailed(-1)，但业务码 -5 必须透传到回调第 4 参，
    // 供客户端精准提示"您已被禁言"（而非走兜底文案）。
    int? capturedCode;
    int? capturedStatus;
    s.client.setMessageStatusListener((id, status, _, [code]) {
      capturedStatus = status;
      capturedCode = code;
    });
    s.broker.autoAckOnSend = false; // 不自动回 ACK
    s.broker.addGroup('9001', ['1001']);
    await s.connectAs('1001');
    await s.client.sendGroupTextMessage('9001', 'hi');
    await s.pump();
    // 手动回禁言 ACK（服务端 ProtoResponseCode.MUTED = -5）
    s.broker.emit('1001', groupSendAck(code: -5));
    await s.pump();
    expect(capturedStatus, -1); // status 翻译为 sendFailed
    expect(capturedCode, -5); // 业务码透传
  });

  test('G5: 群发失败（code=0）→ 业务码 0 透传到回调（非 null）', () async {
    // 普通失败链路也透传服务端 code，客户端可按需区分；本测钉住"非吞码"。
    // （status 翻译为 sendFailed 由 G2 覆盖；本测只钉 code 透传，故自持 listener）
    int? capturedCode;
    s.client.setMessageStatusListener((id, status, _, [code]) {
      capturedCode = code;
    });
    s.broker.autoAckOnSend = false;
    s.broker.addGroup('9001', ['1001']);
    await s.connectAs('1001');
    await s.client.sendGroupTextMessage('9001', 'hi');
    await s.pump();
    s.broker.emit('1001', groupSendAck(code: 0));
    await s.pump();
    expect(capturedCode, 0);
  });

  test('G3: 群发重连到写失败 channel → 退避 3 次后失败', () async {
    s.broker.addGroup('9001', ['1001']);
    await s.connectAs('1001');
    await s.pump();
    s.client.disconnect();
    await s.pump();
    await s.client.sendGroupTextMessage('9001', 'hi'); // 群发入队
    await s.pump();
    expect(s.client.pendingSendCount, 1);

    s.broker.autoAckOnSend = false;
    final badCh = s.broker.register('1001');
    badCh.throwOnAdd = true;
    await s.client.connect('1001', 'tok-1001', 'rt-1001',
        channelFactory: (url, headers, ping) => badCh);
    // connect 内 _flushPendingMessages → _executeRetrySend → _sendWsOnly(群分支) 抛 → 退避
    await Future.delayed(const Duration(seconds: 13));
    await s.pump();
    expect(statusLog, contains(-1));
    expect(s.client.pendingSendCount, 0);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
