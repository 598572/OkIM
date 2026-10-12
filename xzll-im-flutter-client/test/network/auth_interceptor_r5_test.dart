import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/auth_response.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/request_model.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/interceptors/auth_interceptor.dart';
import 'package:xzll_im_flutter_client/network/token_invalid.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

/// PP-056：Dio 栈补齐「token 失效(-13) → 刷新 → 重试 / 回登录页」。
///
/// 网关以 **HTTP 200 + body.code == -13** 返回失效（RestAuthenticationEntryPoint），
/// Dio 视其为成功 → 必须拦 onResponse；HTTP 401 走 onError。
class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this._script);

  final List<ResponseBody> _script;
  final List<RequestOptions> requests = [];
  int _cursor = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (_cursor >= _script.length) {
      return ResponseBody.fromString('{"code":1}', 200, headers: _json);
    }
    return _script[_cursor++];
  }

  @override
  void close({bool force = false}) {}

  static const Map<String, List<String>> _json = {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  };

  static ResponseBody jsonBody(String body, int status) =>
      ResponseBody.fromString(body, status, headers: _json);
}

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository({this.refreshSucceeds = true});

  final bool refreshSucceeds;
  int refreshCalls = 0;

  @override
  Future<ApiResponse<AuthResponse>> refreshToken(String refreshToken) async {
    refreshCalls++;
    if (!refreshSucceeds) {
      return ApiResponse<AuthResponse>(code: -1, message: 'refreshToken 已过期');
    }
    return ApiResponse<AuthResponse>(
      code: 1,
      data: AuthResponse(
        token: 'new-access-token',
        refreshToken: 'new-refresh-token',
        tokenHead: 'Bearer',
        expiresIn: 3600,
      ),
    );
  }

  @override
  Future<ApiResponse> validateToken(String accessToken) async =>
      ApiResponse(code: 1);

  @override
  Future<Map<String, dynamic>> register(RegisterRequest request) async => {};

  @override
  Future<Map<String, dynamic>> login(LoginRequest request) async => {};

  @override
  Future<Map<String, dynamic>> logout(String accessToken, String userId) async => {};
}

void main() {
  // SharedPreferences.setMockInitialValues 需要绑定初始化
  TestWidgetsFlutterBinding.ensureInitialized();

  group('isDioTokenInvalid（纯函数）', () {
    test('Map 响应体 code==-13 → 失效', () {
      final err = DioException(
        requestOptions: RequestOptions(path: '/x'),
        response: Response(
          requestOptions: RequestOptions(path: '/x'),
          data: {'code': -13},
        ),
      );
      expect(isDioTokenInvalid(err), isTrue);
    });

    test('字符串响应体解析出 code==-13 → 失效', () {
      final err = DioException(
        requestOptions: RequestOptions(path: '/x'),
        response: Response(
          requestOptions: RequestOptions(path: '/x'),
          data: '{"code":-13,"msg":"无效token"}',
        ),
      );
      expect(isDioTokenInvalid(err), isTrue);
    });

    test('code==-200 业务失败 → 不是失效（不误触发刷新）', () {
      final err = DioException(
        requestOptions: RequestOptions(path: '/x'),
        response: Response(
          requestOptions: RequestOptions(path: '/x'),
          data: {'code': -200},
        ),
      );
      expect(isDioTokenInvalid(err), isFalse);
    });

    test('无响应体 → 不是失效', () {
      expect(
        isDioTokenInvalid(DioException(requestOptions: RequestOptions(path: '/x'))),
        isFalse,
      );
    });
  });

  group('AuthInterceptor 端到端（脚本化 adapter）', () {
    late _ScriptedAdapter adapter;
    late HttpClientAdapter original;

    setUp(() {
      // 不启动 widget 树：GetX 的 testMode 让路由/依赖在纯 Dart 测试里可用，
      // 也避免 testWidgets 的 FakeAsync 与 Dio 内部异步链互相卡死。
      Get.testMode = true;
      original = DioClient.dio.httpClientAdapter;
    });

    tearDown(() {
      DioClient.dio.httpClientAdapter = original;
      Get.reset();
    });

    void seedLoggedIn({bool refreshSucceeds = true}) {
      SharedPreferences.setMockInitialValues({});
      final appData = AppData();
      Get.put(appData);
      appData.setAuthState(
        user: User(id: 'u1', userName: 'okim', avatar: 'http://x/old.png'),
        accessToken: 'old-access-token',
        refreshToken: 'old-refresh',
      );
      Get.put<AuthRepository>(_FakeAuthRepository(refreshSucceeds: refreshSucceeds));
    }

    test('HTTP 200 + code:-13 → GET 刷新后自动重试，且带新 token', () async {
      seedLoggedIn();
      adapter = _ScriptedAdapter([
        _ScriptedAdapter.jsonBody('{"code":-13,"msg":"token失效"}', 200),
        _ScriptedAdapter.jsonBody('{"code":1,"data":{"ok":true}}', 200),
      ]);
      DioClient.dio.httpClientAdapter = adapter;

      final resp = await DioClient.get<dynamic>('/im-business/api/moments/list');

      expect(adapter.requests.length, 2, reason: 'PP-056：刷新成功后必须重试原请求');
      expect(
        adapter.requests[1].headers['Authorization'],
        contains('new-access-token'),
        reason: '重试必须带刷新后的新 token',
      );
      expect((resp.data as Map)['code'], 1);
    });

    test('HTTP 401 + code:-13（走 onError）同样刷新重试', () async {
      seedLoggedIn();
      adapter = _ScriptedAdapter([
        _ScriptedAdapter.jsonBody('{"code":-13,"msg":"token失效"}', 401),
        _ScriptedAdapter.jsonBody('{"code":1,"data":{"ok":true}}', 200),
      ]);
      DioClient.dio.httpClientAdapter = adapter;

      final resp = await DioClient.get<dynamic>('/im-business/api/friend/list');

      expect(adapter.requests.length, 2);
      expect((resp.data as Map)['code'], 1);
    });

    test('写操作(POST) 收到 -13 不自动重试（防重放）', () async {
      seedLoggedIn();
      adapter = _ScriptedAdapter([
        _ScriptedAdapter.jsonBody('{"code":-13,"msg":"token失效"}', 200),
      ]);
      DioClient.dio.httpClientAdapter = adapter;

      final resp = await DioClient.post<dynamic>('/im-business/api/post/like', data: {});

      expect(
        adapter.requests.length,
        1,
        reason: 'PP-056：POST 属写操作，刷新重试有重放风险',
      );
      expect((resp.data as Map)['code'], -13, reason: '仍把原始失效响应交回上层提示');
    });

    test('刷新失败 → 清本地登录态', () async {
      seedLoggedIn(refreshSucceeds: false);
      adapter = _ScriptedAdapter([
        _ScriptedAdapter.jsonBody('{"code":-13,"msg":"token失效"}', 200),
      ]);
      DioClient.dio.httpClientAdapter = adapter;

      await DioClient.get<dynamic>('/im-business/api/friend/list');

      expect(Get.find<AppData>().token.value, isEmpty);
      expect(Get.find<AppData>().refreshToken.value, isEmpty);
    });

    test('刷新成功 → SDK token 同步（CH7W-097 上传链路）', () async {
      seedLoggedIn();
      // 用例隔离：前一用例（刷新失败）置位的刷新冷却会挡住本用例的刷新链路
      DioClient.dio.interceptors.whereType<AuthInterceptor>().first
          .resetRefreshFailureForTest();
      XZLLIMClient().updateToken('sdk-stale-token');
      adapter = _ScriptedAdapter([
        _ScriptedAdapter.jsonBody('{"code":-13,"msg":"token失效"}', 200),
        _ScriptedAdapter.jsonBody('{"code":1,"data":{"ok":true}}', 200),
      ]);
      DioClient.dio.httpClientAdapter = adapter;

      await DioClient.get<dynamic>('/im-business/api/friend/list');

      expect(
        XZLLIMClient().debugToken,
        'new-access-token',
        reason: 'CH7W-097：拦截器刷新成功后必须把新 token 同步给 SDK，'
            '否则媒体上传/下载仍带 connect 时的旧 token 被网关拒绝',
      );
    });
  });
}
