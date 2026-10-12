import 'package:flutter_test/flutter_test.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

/// 好友在线状态推送（PRESENCE_PUSH）→ _handleFriendPresencePush 分发。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('收到 PRESENCE_PUSH 上线 → friendPresenceListener 收到 fromUserId+online=true', () async {
    final events = <(String, bool)>[];
    s.client.setFriendPresenceListener((fromUserId, online) {
      events.add((fromUserId, online));
    });
    await s.connectAs('1001');

    s.client.dispatchRaw(friendPresencePush(from: '1002', online: true));
    await s.pump();

    expect(events, [('1002', true)]);
  });

  test('收到 PRESENCE_PUSH 下线 → friendPresenceListener 收到 online=false', () async {
    final events = <(String, bool)>[];
    s.client.setFriendPresenceListener((fromUserId, online) {
      events.add((fromUserId, online));
    });
    await s.connectAs('1001');

    s.client.dispatchRaw(friendPresencePush(from: '1002', online: false));
    await s.pump();

    expect(events, [('1002', false)]);
  });

  test('未设置 friendPresenceListener → 收到 PRESENCE_PUSH 不抛异常', () async {
    await s.connectAs('1001');
    s.client.dispatchRaw(friendPresencePush(from: '1002', online: true));
    await s.pump();
  });

  test('PRESENCE_PUSH 走 broker 下行帧 → 监听器命中（生产相同 decode 路径）', () async {
    final events = <(String, bool)>[];
    s.client.setFriendPresenceListener((fromUserId, online) {
      events.add((fromUserId, online));
    });
    await s.connectAs('1001');

    s.broker.emit('1001', friendPresencePush(from: '1002', online: true));
    await s.pump();

    expect(events, [('1002', true)]);
  });
}
