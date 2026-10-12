import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/enum/divice_type.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/repository/impl/auth_repository_impl.dart';
import 'package:xzll_im_flutter_client/screens/auth/login/login_controller.dart';
import 'package:xzll_im_flutter_client/screens/auth/register/register_controller.dart';

/// B-R5-1 认证与会话生命周期（PP-060 / PP-058）。
///
/// 两条都是「凭据 / 身份上报」的契约问题：
/// - PP-060：access token 不得出现在 URL query（网关/Nginx access log、代理、APM 落盘）
/// - PP-058：登录/注册上报的设备类型必须来自真机，不得写死 android
///   （服务端按 userId:deviceTypeCode:md5 分端存 token；写死会让 iOS 的 token
///    进错槽 → 校验恒失败 → 登出删错槽 → 设备管理把本机列为「其他设备」）
void main() {
  /// 记录被捕获的请求；插入的拦截器立即 reject，请求不会真的发出。
  final captured = <RequestOptions>[];

  setUp(() {
    captured.clear();
    final capture = InterceptorsWrapper(
      onRequest: (options, handler) {
        captured.add(options);
        handler.reject(
          DioException(requestOptions: options, type: DioExceptionType.cancel),
        );
      },
    );
    DioClient.dio.interceptors.insert(0, capture);
    addTearDown(() => DioClient.dio.interceptors.remove(capture));
  });

  group('PP-060 validateToken 不得把 access token 放进 URL', () {
    test('请求 URL 无 token query 参数，且 token 不出现在 URL 任何位置', () async {
      Get.put(AppData());

      // 捕获拦截器会 reject，仓库层不吞异常 → 这里主动接住，只验证请求形态
      try {
        await AuthRepositoryImpl().validateToken('secret-token-abc');
      } catch (_) {
        // 预期：请求被拦截器取消，不影响对 URL/body 形态的断言
      }

      expect(captured, isNotEmpty, reason: '应捕获到 validateToken 请求');
      final opts = captured.first;
      final url = opts.uri.toString();

      expect(
        opts.uri.queryParameters.containsKey('token'),
        isFalse,
        reason: 'PP-060：token 不得作为 query 参数（会进网关/Nginx access log）',
      );
      expect(
        url.contains('secret-token-abc'),
        isFalse,
        reason: 'PP-060：access token 不得出现在 URL 任何位置',
      );
      // token 仍必须通过 body 送达服务端（服务端 /validate 只读 body 字段）
      expect(
        opts.data?.toString().contains('secret-token-abc'),
        isTrue,
        reason: 'token 必须仍走请求体',
      );
    });
  });

  group('PP-058 登录/注册上报的设备类型来自真机', () {
    test('登录请求 deviceType == 真机类型（不写死 android）', () {
      final req = buildLoginRequest(username: 'u1', password: 'p1');

      expect(req.deviceType, DeviceType.currentDeviceType.code);
      if (!Platform.isAndroid) {
        expect(
          req.deviceType,
          isNot(DeviceType.android.code),
          reason: 'PP-058：非 Android 平台不得上报 android 码',
        );
      }
    });

    test('注册请求 terminalType == 真机类型（不写死 android）', () {
      final code = buildRegisterTerminalTypeCode();

      expect(code, DeviceType.currentDeviceType.code);
      if (!Platform.isAndroid) {
        expect(
          code,
          isNot(DeviceType.android.code),
          reason: 'PP-058：非 Android 平台不得上报 android 码',
        );
      }
    });
  });
}
