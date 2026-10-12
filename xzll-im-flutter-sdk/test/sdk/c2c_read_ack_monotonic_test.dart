import 'package:flutter_test/flutter_test.dart';

import 'package:xzll_im_sdk/src/models/xzll_im_message.dart';
import 'package:xzll_im_sdk/src/utils/chat_id_utils.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

// 固定 uuid（sendTextMessage 的 clientMsgId 经 uuidStringToBytes 编码，必须是合法 uuid 格式）
const _c9 = '33333333-3333-3333-3333-333333333333';

/// fix-c2c-read-flaky：updateMessageStatus 无单调守卫，迟到/重试 ACK 会把
/// 已读(4) 降回未读。修复前 `_handleAckMessage` → updateMessageStatus 无条件
/// 覆盖 status；修复后只升不降（与 _mergeMessageRow 的 status 只升不降一致）。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('已读(4) 后迟到 ACK(1) 不降级回未读', () async {
    await s.connectAs('1001');
    final chatId = ChatIdUtils.generateC2CChatId('1001', '1002');

    // 发送消息 → broker 自动回 serverReceived(1) ACK → DB status=1，msgId 回填
    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c9);
    await s.pump();

    var rows = await s.client.getLatestMessagesByChatId(chatId, limit: 10);
    expect(rows, isNotEmpty);
    expect(rows.first.status.code, XZLLMessageStatus.serverReceived.code);
    final serverMsgId = rows.first.msgId;
    expect(serverMsgId, isNotEmpty);

    // 对方已读回执（水位线）→ DB status=4
    s.broker.emit('1001',
        readReceiptPush(from: '1002', to: '1001', lastReadMsgId: serverMsgId, chatType: 1));
    await s.pump();
    rows = await s.client.getLatestMessagesByChatId(chatId, limit: 10);
    expect(rows.first.status.code, XZLLMessageStatus.readed.code);

    // 迟到 ACK(status=1) 到达 → 修复前被无条件覆盖回 serverReceived(1)
    s.broker.emit('1001', c2cAck(clientMsgId: _c9, status: 1, msgId: serverMsgId));
    await s.pump();
    rows = await s.client.getLatestMessagesByChatId(chatId, limit: 10);
    expect(rows.first.status.code, XZLLMessageStatus.readed.code,
        reason: '已读(4) 不能被迟到 ACK(1) 降级');
  });

  test('已读(4) 后迟到送达 ACK(3) 同样不降级', () async {
    await s.connectAs('1001');
    final chatId = ChatIdUtils.generateC2CChatId('1001', '1002');

    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c9);
    await s.pump();
    var rows = await s.client.getLatestMessagesByChatId(chatId, limit: 10);
    final serverMsgId = rows.first.msgId;

    s.broker.emit('1001',
        readReceiptPush(from: '1002', to: '1001', lastReadMsgId: serverMsgId, chatType: 1));
    await s.pump();
    rows = await s.client.getLatestMessagesByChatId(chatId, limit: 10);
    expect(rows.first.status.code, XZLLMessageStatus.readed.code);

    // 送达 ACK(3) 迟到 → 不得把已读(4) 降回未读(3)
    s.broker.emit('1001', c2cAck(clientMsgId: _c9, status: 3, msgId: serverMsgId));
    await s.pump();
    rows = await s.client.getLatestMessagesByChatId(chatId, limit: 10);
    expect(rows.first.status.code, XZLLMessageStatus.readed.code,
        reason: '已读(4) 不能被迟到送达 ACK(3) 降级');
  });

  test('正常升级不受影响：serverReceived(1) → readed(4)', () async {
    await s.connectAs('1001');
    final chatId = ChatIdUtils.generateC2CChatId('1001', '1002');

    await s.client.sendTextMessage('1002', 'hi', clientMsgId: _c9);
    await s.pump();
    var rows = await s.client.getLatestMessagesByChatId(chatId, limit: 10);
    expect(rows.first.status.code, XZLLMessageStatus.serverReceived.code);
    final serverMsgId = rows.first.msgId;

    // 已读回执 → 4（1→4 是升级，必须生效）
    s.broker.emit('1001',
        readReceiptPush(from: '1002', to: '1001', lastReadMsgId: serverMsgId, chatType: 1));
    await s.pump();
    rows = await s.client.getLatestMessagesByChatId(chatId, limit: 10);
    expect(rows.first.status.code, XZLLMessageStatus.readed.code);
  });
}
