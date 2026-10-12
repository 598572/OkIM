import 'package:flutter_test/flutter_test.dart';

import '../fakes/sdk_test_harness.dart';

/// REQ-FIX-009（改动点 2）：connect() 重建 _channel 前必须先关闭旧 channel。
///
/// 背景：切换账号/重连时 SDK 直接覆盖 _channel，旧 TCP 不关，
/// 服务端仍把它当活跃连接（心跳/业务帧照收），产生僵尸连接。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('connect 重建 channel 前关闭旧 channel（切换账号不泄漏旧 TCP）', () async {
    // 第一次以 u1 连接
    await s.connectAs('u1');
    final oldChannel = s.channelOf('u1');
    expect(oldChannel.isClosed, isFalse);

    // 第二次以 u2 连接（模拟切换账号）：旧 channel 必须被关闭
    await s.connectAs('u2');
    expect(oldChannel.isClosed, isTrue,
        reason: 'connect() 重建 _channel 前必须先关闭旧 channel，否则旧 TCP 泄漏成僵尸连接');
    expect(s.channelOf('u2').isClosed, isFalse);
  });

  test('旧 channel 未建立时 connect 不抛异常（null 安全）', () async {
    // 直接 connect（无旧 channel）：close 逻辑应对 _channel == null 安全
    await s.connectAs('u3');
    expect(s.channelOf('u3').isClosed, isFalse);
  });
}
