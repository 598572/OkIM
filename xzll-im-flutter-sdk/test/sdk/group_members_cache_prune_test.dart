import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/src/config/xzll_im_config.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';

import '../fakes/sdk_test_harness.dart';

/// 走查回归实锤：upsertGroupMembers 原实现只增不删——已退群成员（如群助手
/// 停用后的机器人）永久残留缓存，memberCount 在新旧名单间来回跳
/// （「已读 0/4」↔「已读 0/5」）。修复后真·覆盖语义：保存后缓存==最新名单。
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

  test('saveGroupMembers 覆盖语义：名单里消失的成员从缓存剪除', () async {
    // 第一次保存：5 人名单（含机器人 bot）
    await s.client.saveGroupMembers('g1', [
      {'userId': 'u1', 'nickname': '甲', 'memberRole': 1},
      {'userId': 'u2', 'nickname': '乙', 'memberRole': 3},
      {'userId': 'u3', 'nickname': '丙', 'memberRole': 3},
      {'userId': 'u4', 'nickname': '丁', 'memberRole': 3},
      {'userId': 'bot', 'nickname': 'AI助手', 'memberRole': 3},
    ]);
    var cached = await s.client.getCachedGroupMembers('g1');
    expect(cached.length, 5);

    // 第二次保存：机器人已退群（服务端名单只剩 4 人）→ 缓存必须同步剪掉 bot
    await s.client.saveGroupMembers('g1', [
      {'userId': 'u1', 'nickname': '甲', 'memberRole': 1},
      {'userId': 'u2', 'nickname': '乙', 'memberRole': 3},
      {'userId': 'u3', 'nickname': '丙', 'memberRole': 3},
      {'userId': 'u4', 'nickname': '丁', 'memberRole': 3},
    ]);
    cached = await s.client.getCachedGroupMembers('g1');

    expect(cached.length, 4, reason: '已退出的成员必须从缓存剪除，否则成员数来回跳');
    expect(cached.any((m) => m['userId'] == 'bot'), isFalse);
  });

  test('saveGroupMembers 覆盖语义不误伤其他群缓存', () async {
    await s.client.saveGroupMembers('gA', [
      {'userId': 'a1', 'nickname': 'A1'},
    ]);
    await s.client.saveGroupMembers('gB', [
      {'userId': 'b1', 'nickname': 'B1'},
    ]);

    // 重存 gA 名单（不含 b1）→ 只剪 gA 自己的，gB 缓存不受影响
    await s.client.saveGroupMembers('gA', [
      {'userId': 'a2', 'nickname': 'A2'},
    ]);

    final ga = await s.client.getCachedGroupMembers('gA');
    final gb = await s.client.getCachedGroupMembers('gB');
    expect(ga.length, 1);
    expect(ga.first['userId'], 'a2');
    expect(gb.length, 1);
    expect(gb.first['userId'], 'b1');
  });
}
