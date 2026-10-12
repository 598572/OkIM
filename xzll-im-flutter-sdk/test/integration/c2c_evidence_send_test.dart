// R05 旅程 B 造数工具：002 → 003 C2C 文本消息（用于聊天搜索有结果态验证）
//
// 用法（在 xzll-im-flutter-sdk 目录）：
//   C2C_EVIDENCE=1 C2C_TOKEN=<002 token> C2C_TEXT=<内容> \
//   flutter test test/integration/c2c_evidence_send_test.dart
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

void main() {
  final enabled = Platform.environment['C2C_EVIDENCE'] == '1';
  final token = Platform.environment['C2C_TOKEN'] ?? '';

  test('R05 旅程B造数：C2C 文本消息发送（002→003）', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final client = XZLLIMClient();
    client.init(XZLLIMConfig.dev(
      appId: 'c2c-evidence',
      baseUrl: 'http://47.93.209.60:8090',
      wsBaseUrl: 'ws://47.93.209.60:8090',
    ));

    final connectDone = Completer<bool>();
    await client.connect('146537937920', token, token, callback: (ok, {errorMsg}) {
      if (!connectDone.isCompleted) connectDone.complete(ok);
      if (!ok) connectDone.completeError(StateError('连接失败: $errorMsg'));
    });
    await connectDone.future.timeout(const Duration(seconds: 30));

    // C2C_COUNT 支持批量造数（默认 1 条）：用于 CH7W-021 搜索加载更多（需 >20 条）
    final count = int.tryParse(Platform.environment['C2C_COUNT'] ?? '1') ?? 1;
    for (var i = 1; i <= count; i++) {
      final sendDone = Completer<bool>();
      await client.sendTextMessage(
          '146539089920', '${Platform.environment['C2C_TEXT'] ?? ''} #$i',
          callback: (ok, {clientMsgId, serverMsgId, content, errorMsg}) {
        if (!sendDone.isCompleted) sendDone.complete(ok);
        if (!ok) sendDone.completeError(StateError('发送失败: $errorMsg'));
      });
      await sendDone.future.timeout(const Duration(seconds: 15),
          onTimeout: () => true); // 发送为 fire-and-forget，超时不视为失败
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }, skip: enabled ? false : '需要 C2C_EVIDENCE=1（真实服务器集成取证）');
}
