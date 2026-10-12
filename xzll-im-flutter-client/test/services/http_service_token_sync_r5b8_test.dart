import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/auth_response.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/request_model.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_flutter_client/services/http_service.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

/// CH7W-097 复核 P1：HttpService._attemptTokenRefresh 是全库第三条「刷新成功
/// 换新 token」路径（会话列表热路径 conversation_service 走它），成功分支必须
/// 与拦截器/splash 一致地把新 token 同步给 SDK，否则媒体上传 401 在该路径复发。
class _SyncFakeRepo implements AuthRepository {
  @override
  Future<ApiResponse<AuthResponse>> refreshToken(String refreshToken) async =>
      ApiResponse<AuthResponse>(
        code: 1,
        data: AuthResponse(
          token: 'new-access-token',
          refreshToken: 'new-refresh-token',
          tokenHead: 'Bearer',
          expiresIn: 3600,
        ),
      );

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

/// 可编程序列的 http 客户端替身：第一次返回 -13（触发刷新），其后返回成功。
class _SeqClient extends http.BaseClient {
  _SeqClient(this.responses);
  final List<http.Response> responses;
  int _i = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final r = responses[_i.clamp(0, responses.length - 1)];
    _i++;
    return http.StreamedResponse(
      Stream.value(r.bodyBytes),
      r.statusCode,
      headers: r.headers,
    );
  }
}

void main() {
  group('CH7W-097 HttpService 刷新路径同步 SDK token（复核 P1）', () {
    test('GET 触发刷新成功 → SDK token 同步', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final appData = AppData();
      Get.put(appData);
      Get.put<AuthRepository>(_SyncFakeRepo());
      appData.setAuthState(
        user: User(id: 'u1', userName: 'okim', avatar: 'http://x/old.png'),
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );
      XZLLIMClient().updateToken('sdk-stale-token');

      final svc = HttpService.forTest(
        client: _SeqClient([
          http.Response.bytes(utf8.encode('{"code":-13,"msg":"token失效"}'), 200),
          http.Response.bytes(utf8.encode('{"code":1,"data":{"ok":true}}'), 200),
        ]),
      );

      final resp = await svc.get(Uri.parse('http://test/im-business/api/friend/list'));

      expect(
        jsonDecode(resp.body)['code'],
        1,
        reason: '刷新成功后必须重试原请求且业务成功',
      );
      expect(
        XZLLIMClient().debugToken,
        'new-access-token',
        reason: '复核 P1：HttpService 刷新成功路径必须与拦截器/splash 一致同步 SDK token，'
            '否则会话列表等热路径刷新后媒体上传仍 401',
      );
    });
  });
}
