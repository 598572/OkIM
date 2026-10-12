import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';

import '../fakes/sdk_test_harness.dart';

void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  // 方式 A：只 new 一个 client 扮演 A；B 侧只验证 broker 是否向 B 的 channel 注入了正确推送。
  test('C12: A 发给 B → B 的 channel 收到 C2C_MSG_PUSH（服务端分发正确）', () async {
    final chanB = s.broker.register('1002'); // B 占位（不实例化第二个 client）
    await s.connectAs('1001');
    await s.client.sendTextMessage('1002', 'hello');
    await s.pump();

    expect(chanB.receivedFrames, isNotEmpty);
    final resp = ImProtoResponse.fromBuffer(chanB.receivedFrames.last);
    expect(resp.type, MsgType.C2C_MSG_PUSH);

    final push = C2CMsgPush.fromBuffer(resp.payload);
    expect(push.content, 'hello');
  });
}
