import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/services/call_service.dart';

/// PP-073（2026-09-17 更正后·轻量修）：`answerCall` 失败时调用方拿不到结果。
///
/// 原描述「假接通（仍进通话页）」**不成立**——紧随的 `getToken` 失败会抛，
/// 进通话页在其后，且 `accept()` 外层 catch 会给用户「接听失败」提示。
/// 真实残留只有一条：**接听失败时仍发出一条 WS 接听信令**。
///
/// 本组用例钉住「调用方能判断接听成功与否」这个前提——没有它，
/// 调用方无从决定要不要发信令。
class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this._body);

  final String _body;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return ResponseBody.fromString(
      _body,
      200,
      headers: const {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late HttpClientAdapter original;

  setUp(() {
    Get.put(AppData());
    original = DioClient.dio.httpClientAdapter;
  });
  tearDown(() {
    DioClient.dio.httpClientAdapter = original;
    Get.reset();
  });

  test('服务端返回成功 → answerCall 返回 true', () async {
    DioClient.dio.httpClientAdapter = _ScriptedAdapter(
      '{"code":1,"msg":"接听成功"}',
    );

    final ok = await CallService.answerCall('session-1');

    expect(ok, isTrue);
  });

  test('服务端返回失败（通话不存在）→ answerCall 返回 false，不抛', () async {
    DioClient.dio.httpClientAdapter = _ScriptedAdapter(
      '{"code":-1,"msg":"通话不存在"}',
    );

    final ok = await CallService.answerCall('session-1');

    expect(ok, isFalse, reason: 'PP-073：调用方必须能判断接听失败，才能决定不发 WS 信令');
  });
}
