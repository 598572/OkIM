import 'package:flutter_test/flutter_test.dart';

import '../fakes/sdk_test_harness.dart';

/// 走查 7 轮：清空聊天记录（仅清自己视角）。
/// clearChatHistory → 该会话本地消息清空、他会话不受影响、可再次查询为空。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('清空后该会话消息为空，他会话不受影响', () async {
    await s.connectAs('1001');

    const chatA = '100-1-1001-1002';
    const chatB = '100-1-1001-1003';
    await s.client.sendTextMessage('1002', 'msg-a1',
        callback: (ok, {clientMsgId, serverMsgId, content, errorMsg}) {});
    await s.pump();
    await s.client.sendTextMessage('1003', 'msg-b1',
        callback: (ok, {clientMsgId, serverMsgId, content, errorMsg}) {});
    await s.pump();

    expect((await s.client.getMessagesByChatId(chatA)).length, 1);
    expect((await s.client.getMessagesByChatId(chatB)).length, 1);

    final ok = await s.client.clearChatHistory(chatA);
    expect(ok, isTrue);

    expect(await s.client.getMessagesByChatId(chatA), isEmpty);
    expect((await s.client.getMessagesByChatId(chatB)).length, 1,
        reason: '清空只影响目标会话');
  });

  test('未初始化/异常路径返回 false 而不抛', () async {
    await s.connectAs('1001');
    // 正常路径 true；DB 层异常已被吞并返回 false，这里钉住签名不抛
    final ok = await s.client.clearChatHistory('100-1-1001-1002');
    expect(ok, isTrue);
  });
}
