import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/src/config/xzll_im_config.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

/// 走查反馈：冷启动会话列表先显示裸 userId/占位头像、服务端回来整列表
/// 跳一遍。修复：enrich 拿到的昵称/头像落盘（conversations 表 v12 列
/// targetUserName/targetUserAvatar），冷启动首帧即完整形态。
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
    await s.connectAs('u1');
  });

  tearDown(() {
    XZLLIMClient.debugHttpClient = null;
  });

  /// 用真实推送链路造一条 C2C 会话行（与生产 decode 路径同构）
  Future<void> seedC2CConversation() async {
    s.broker.emit(
      'u1',
      c2cPush(msgId: '9001', from: 'u2', to: 'u1', content: '在吗'),
    );
    await s.pump();
  }

  Future<String> firstChatId() async {
    // c2c push 落库跨多个异步步（消息入库→会话 upsert），多轮 pump 等稳
    for (var i = 0; i < 10; i++) {
      final rows = await s.client.getConversations();
      if (rows.isNotEmpty) return rows.first['chatId'] as String;
      await s.pump(20);
    }
    final last = await s.client.getConversations();
    return last.first['chatId'] as String;
  }

  test('updateConversationDisplayInfo 落盘后 getConversations 读回', () async {
    await seedC2CConversation();
    final chatId = await firstChatId();

    await s.client.updateConversationDisplayInfo('u1', [
      {'chatId': chatId, 'targetUserName': '小明', 'targetUserAvatar': 'http://a/x.png'},
    ]);

    final rows = await s.client.getConversations();
    final row = rows.firstWhere((r) => r['chatId'] == chatId);
    expect(row['targetUserName'], '小明');
    expect(row['targetUserAvatar'], 'http://a/x.png');
  });

  test('空值不覆盖已有展示信息', () async {
    await seedC2CConversation();
    final chatId = await firstChatId();

    await s.client.updateConversationDisplayInfo('u1', [
      {'chatId': chatId, 'targetUserName': '小明', 'targetUserAvatar': 'http://a/x.png'},
    ]);
    // 昵称为空的一条：只更新头像，昵称保留
    await s.client.updateConversationDisplayInfo('u1', [
      {'chatId': chatId, 'targetUserName': '', 'targetUserAvatar': 'http://a/y.png'},
    ]);

    final rows = await s.client.getConversations();
    final row = rows.firstWhere((r) => r['chatId'] == chatId);
    expect(row['targetUserName'], '小明', reason: '空昵称不得冲掉已有值');
    expect(row['targetUserAvatar'], 'http://a/y.png');
  });
}
