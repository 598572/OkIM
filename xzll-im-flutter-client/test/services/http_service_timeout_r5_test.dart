import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/services/http_service.dart';

/// PP-142：首屏链路无超时。
///
/// `lastChatList` 走 HttpService（基于 `http` 包），原先**无任何超时** ——
/// 会话列表接口挂起时 `loadConversations` 的 await 永不返回、
/// `isLoading` 永不复位（finally 也到不了）→ 首屏永久转圈。
///
/// 真机实测过「5.04 秒才失败」的场景；若服务端真挂起，就是无限等待。
void main() {
  setUp(() => Get.put(AppData()));
  tearDown(() => Get.reset());

  test('请求挂起 → 按超时抛出，不永久等待', () async {
    final client = MockClient((_) async {
      await Future.delayed(const Duration(seconds: 3));
      return http.Response('{"code":1}', 200);
    });
    final svc = HttpService.forTest(
      client: client,
      timeout: const Duration(milliseconds: 80),
    );

    await expectLater(
      svc.post(
        Uri.parse('http://h/im-business/api/chat/lastChatList'),
        body: '{}',
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('GET 同样受超时约束', () async {
    final client = MockClient((_) async {
      await Future.delayed(const Duration(seconds: 3));
      return http.Response('{"code":1}', 200);
    });
    final svc = HttpService.forTest(
      client: client,
      timeout: const Duration(milliseconds: 80),
    );

    await expectLater(
      svc.get(Uri.parse('http://h/im-business/api/x')),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('正常响应不受超时影响（不误伤）', () async {
    final client = MockClient((_) async => http.Response('{"code":1}', 200));
    final svc = HttpService.forTest(
      client: client,
      timeout: const Duration(seconds: 5),
    );

    final resp = await svc.post(
      Uri.parse('http://h/im-business/api/x'),
      body: '{}',
    );

    expect(resp.statusCode, 200);
  });

  test('超时值口径与 user_api 一致（15s，不新造口径）', () {
    expect(kHttpTimeout, const Duration(seconds: 15));
  });
}
