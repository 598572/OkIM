// CH7W-069 双机取证工具：真实 WS 连接 + 群@消息协议级发送
//
// 用法（在 xzll-im-flutter-sdk 目录）：
//   AT_EVIDENCE=1 AT_TOKEN=<002web token> AT_GROUP=<groupId> \
//   AT_TARGET=<被@用户id> AT_TEXT=<内容> flutter test test/integration/at_evidence_send_test.dart
//
// 环境变量缺省时整体 skip（默认跳过，不进常规回归）。
// 链路：Dart VM dart:io WebSocket（带 token/uid header）→ nginx /websocket → im-connect
//       → MQ → im-business 落库 → 广播 → 手机 003 端 WS 推送。
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

void main() {
  final enabled = Platform.environment['AT_EVIDENCE'] == '1';
  final token = Platform.environment['AT_TOKEN'] ?? '';
  final refresh = Platform.environment['AT_TOKEN'] ?? '';

  test('CH7W-069 取证：真实 WS 群@发送（002→群008→@003）', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final client = XZLLIMClient();
    client.init(XZLLIMConfig.dev(
      appId: 'at-evidence',
      baseUrl: 'http://47.93.209.60:8090',
      wsBaseUrl: 'ws://47.93.209.60:8090',
    ));

    final connectDone = Completer<bool>();
    await client.connect(
      '146537937920', // 002
      token,
      refresh,
      callback: (ok, {errorMsg}) {
        if (!connectDone.isCompleted) connectDone.complete(ok);
        if (!ok) connectDone.completeError(StateError('连接失败: $errorMsg'));
      },
    );
    await connectDone.future.timeout(const Duration(seconds: 30));

    final sendDone = Completer<bool>();
    client.sendGroupTextMessageWithMention(
      groupId: Platform.environment['AT_GROUP'] ?? '',
      content: Platform.environment['AT_TEXT'] ?? '',
      mentionedUserIds: [Platform.environment['AT_TARGET'] ?? ''],
      callback: (ok, {clientMsgId, serverMsgId, content, errorMsg}) {
        if (!sendDone.isCompleted) sendDone.complete(ok);
        if (!ok) sendDone.completeError(StateError('发送失败: $errorMsg'));
      },
    );
    await sendDone.future.timeout(const Duration(seconds: 15));
  }, skip: enabled ? false : '需要 AT_EVIDENCE=1（真实服务器集成取证）');
}
