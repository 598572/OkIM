import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/src/config/xzll_im_config.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

/// 走查反馈：群聊发送者「一会显示中文昵称一会显示 ID」。
/// 根因：proto 群推送无昵称字段，实时入库 from_nickname 恒空 → 气泡优先读
/// 消息自带昵称，成员表未就绪时兜底显示截断 ID。修复：入库前从本地成员
/// 缓存（group_members.nickname）补昵称。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
    s.client.init(XZLLIMConfig(
      baseUrl: 'http://test.local',
      wsBaseUrl: 'ws://test.local',
      appId: 'test',
    ));
    await s.connectAs('1001');
    s.broker.addGroup('9001', ['1001', '1002']);
  });

  tearDown(() {
    XZLLIMClient.debugHttpClient = null;
  });

  test('群推送入库：从本地成员缓存补 fromNickname', () async {
    // 成员缓存先落盘（进群页/会话加载链路会保存）
    await s.client.saveGroupMembers('9001', [
      {'userId': '1001', 'nickname': '测试账号001', 'memberRole': 1},
      {'userId': '1002', 'nickname': '测试账号0022', 'memberRole': 3},
    ]);

    s.broker.emit(
      '1001',
      groupPush(
        msgId: '8801',
        from: '1002',
        groupId: '9001',
        content: '大家好',
      ),
    );
    await s.pump();

    final msg = await s.client.getMessagesByChatId('100-2-9001');
    final target = msg.firstWhere((m) => m.msgId == '8801');
    expect(target.fromNickname, '测试账号0022',
        reason: '实时入库必须带昵称，否则气泡兜底显示截断 ID');
  });

  test('成员缓存无此人时 fromNickname 留空（渲染层兜底），不写裸 ID', () async {
    s.broker.emit(
      '1001',
      groupPush(
        msgId: '8802',
        from: '9999',
        groupId: '9001',
        content: '陌生人',
      ),
    );
    await s.pump();

    final msg = await s.client.getMessagesByChatId('100-2-9001');
    final target = msg.firstWhere((m) => m.msgId == '8802');
    expect(target.fromNickname ?? '', '',
        reason: '查不到昵称就留空交给渲染层成员表兜底，不落裸 ID');
  });
}
