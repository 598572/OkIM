import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';
import 'package:xzll_im_sdk/src/utils/logger.dart';

import '../fakes/sdk_test_harness.dart';

void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  tearDown(() {
    XZLLIMClient.debugHttpClient = null;
  });

  Future<void> expectAuthHeader(
    Future<void> Function() action,
    String pathPart,
  ) async {
    final captured = <http.Request>[];
    XZLLIMClient.debugHttpClient = MockClient((request) async {
      captured.add(request);
      return http.Response(
        json.encode({'code': 200, 'msg': 'ok'}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    await s.connectAs('1001');
    await action();
    await s.pump();

    expect(captured, isNotEmpty, reason: '应发起 $pathPart 请求');
    final req = captured.first;
    expect(req.url.path, contains(pathPart));
    expect(req.headers['Authorization'], 'Bearer tok-1001');
    expect(req.headers['token'], 'tok-1001');
  }

  test('pinConversation 请求携带 Authorization Bearer 头', () async {
    await expectAuthHeader(
      () => s.client.pinConversation('chat-1', true),
      '/conversation/settings/pin',
    );
  });

  test('muteConversation 请求携带 Authorization Bearer 头', () async {
    await expectAuthHeader(
      () => s.client.muteConversation('chat-1', true),
      '/conversation/settings/mute',
    );
  });

  test('置顶业务失败（code 非 200）：输出失败日志且不误报成功', () async {
    final logs = <String>[];
    XZLLLogger.enable();
    XZLLLogger.testSink = logs.add;
    addTearDown(() {
      XZLLLogger.testSink = null;
      XZLLLogger.disable();
    });
    XZLLIMClient.debugHttpClient = MockClient((request) async {
      return http.Response(
        json.encode({'code': 401, 'msg': 'Not Authenticated'}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    await s.connectAs('1001');
    await s.client.pinConversation('chat-1', true);
    await s.pump();

    expect(
      logs.any((l) => l.contains('服务端置顶设置失败') && l.contains('Not Authenticated')),
      isTrue,
      reason: 'WARNING 应包含失败信息（对应验收场景 THEN）',
    );
    expect(
      logs.any((l) => l.contains('✅ 置顶设置已同步到服务端')),
      isFalse,
      reason: '失败时不得出现成功日志',
    );
  });
}
