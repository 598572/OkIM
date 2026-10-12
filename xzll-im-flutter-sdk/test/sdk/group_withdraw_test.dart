import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';
import 'package:xzll_im_sdk/src/utils/chat_id_utils.dart';
import 'package:xzll_im_sdk/src/utils/proto_converter_util.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

/// 群撤回 SDK 层 characterization 测试。
///
/// 对应 fix-group-withdraw-redo spec：
/// - Req1「群聊撤回请求路由」/「空值请求在客户端被拦截」→ W1/W2/W3
/// - Req3「服务端撤回状态持久化与对端通知」协议 ack-vs-broadcast 区分 → W4/W5/W6/W7
/// 生产代码已存在（codex 修复），本组为回归基线（喂第 8 章）；任何 RED 揭示真实 gap 才改码。
void main() {
  late TestSandbox s;
  late List<int> statusLog;
  late List<({String chatId, String msgId})> withdrawnLog;
  late List<({String msgId, bool success, String reason})> resultLog;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
    statusLog = [];
    withdrawnLog = [];
    resultLog = [];
    s.client.setMessageStatusListener((id, status, _, [code]) => statusLog.add(status));
    s.client.setMessageWithdrawnListener(
        (chatId, msgId) => withdrawnLog.add((chatId: chatId, msgId: msgId)));
    s.client.setGroupWithdrawResultListener((msgId, success, reason) =>
        resultLog.add((msgId: msgId, success: success, reason: reason)));
  });

  // ---- 2.1 路由 + 空值拦截（Req1）----

  test('W1: 群撤回 → 发出 GROUP_WITHDRAW，msgId/groupId/from 非 0（spec 群内发送方撤回消息）',
      () async {
    s.broker.addGroup('9001', ['1001', '1002']);
    await s.connectAs('1001');
    final chatId = ChatIdUtils.generateGroupChatId('9001');

    s.client.withdrawGroupMessage(chatId, '5001');
    await s.pump();

    final frames = s.channelOf('1001').sentFrames;
    expect(frames, isNotEmpty);
    final req = ImProtoRequest.fromBuffer(frames.last);
    expect(req.type, MsgType.GROUP_WITHDRAW);
    final w = GroupWithdrawReq.fromBuffer(req.payload);
    expect(ProtoConverterUtil.int64ToSnowflakeString(w.msgId), '5001');
    expect(ProtoConverterUtil.int64ToSnowflakeString(w.groupId), '9001');
    expect(ProtoConverterUtil.int64ToSnowflakeString(w.from), '1001');
  });

  test('W2: msgId 为空 → 不写 socket（spec 空值请求在客户端被拦截）', () async {
    await s.connectAs('1001');
    final before = s.channelOf('1001').sentCount;
    s.client.withdrawGroupMessage(ChatIdUtils.generateGroupChatId('9001'), '');
    await s.pump();
    expect(s.channelOf('1001').sentCount, before);
  });

  test('W3: chatId 解析 groupId 为空 → 不写 socket（spec 空值请求在客户端被拦截）',
      () async {
    await s.connectAs('1001');
    final before = s.channelOf('1001').sentCount;
    // 'bad-chatid'.split('-') 长度 2 < 3 → groupId 解析为空
    s.client.withdrawGroupMessage('bad-chatid', '5001');
    await s.pump();
    expect(s.channelOf('1001').sentCount, before);
  });

  // ---- 2.2 _handleGroupWithdrawMessage 三分支（Req3 协议区分）----

  test('W4: 失败响应 code!=0 → 结果回调 success=false + pending msgId 回填，不置撤回态（spec 撤回失败可感知）',
      () async {
    await s.connectAs('1001');
    s.client
        .withdrawGroupMessage(ChatIdUtils.generateGroupChatId('9001'), '5001');
    await s.pump();

    s.broker.emit('1001', groupWithdrawResponse(code: -1));
    await s.pump();

    expect(resultLog, hasLength(1));
    expect(resultLog.single.msgId, '5001');
    expect(resultLog.single.success, isFalse);
    expect(statusLog, isEmpty); // 失败不置撤回态
  });

  test('W5: 成功 ack code=0+空 payload → 不触发结果回调也不置状态（spec 协议 ack 分支）',
      () async {
    await s.connectAs('1001');
    s.broker.emit('1001', groupWithdrawResponse(code: 0));
    await s.pump();
    expect(resultLog, isEmpty);
    expect(statusLog, isEmpty);
  });

  test('W4b: 服务端成功广播 code=1 + 有效 payload → 置 withdraw，不回调失败（真实服务端 SUCCESS=1）',
      () async {
    await s.connectAs('1001');
    s.client
        .withdrawGroupMessage(ChatIdUtils.generateGroupChatId('9001'), '5001');
    await s.pump();

    s.broker.emit('1001',
        groupWithdrawPush(msgId: '5001', from: '1001', groupId: '9001', code: 1));
    await s.pump();

    expect(resultLog, isEmpty, reason: 'code=1 是成功广播，不能回调失败');
    expect(statusLog, contains(5)); // 5 = XZLLMessageStatus.withdraw
    expect(withdrawnLog, hasLength(1));
    expect(withdrawnLog.single.msgId, '5001');
  });

  test('W5b: 服务端成功 ack code=1 + 空 payload → 不回调失败不置状态（成功受理）', () async {
    await s.connectAs('1001');
    s.client
        .withdrawGroupMessage(ChatIdUtils.generateGroupChatId('9001'), '5001');
    await s.pump();

    s.broker.emit('1001', groupWithdrawResponse(code: 1));
    await s.pump();

    expect(resultLog, isEmpty, reason: 'code=1 + 空 payload 是成功 ack，不是拒绝');
    expect(statusLog, isEmpty);
  });

  test('W6: 广播 push(from==self) → 置 withdraw(5) + 撤回通知（spec 撤回生效/请求方成功确认）',
      () async {
    await s.connectAs('1001');
    s.broker.emit('1001',
        groupWithdrawPush(msgId: '5001', from: '1001', groupId: '9001'));
    await s.pump();
    expect(statusLog, contains(5)); // 5 = XZLLMessageStatus.withdraw
    expect(withdrawnLog, hasLength(1));
    expect(withdrawnLog.single.msgId, '5001');
  });

  test('W7: 广播 push(from!=self) → 对端亦置 withdraw(5)（spec 对端收到 GroupWithdrawPush）',
      () async {
    await s.connectAs('1001');
    s.broker.emit('1001',
        groupWithdrawPush(msgId: '5001', from: '1002', groupId: '9001'));
    await s.pump();
    expect(statusLog, contains(5));
    expect(withdrawnLog, hasLength(1));
  });
}
