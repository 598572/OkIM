import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/auth_response.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/request_model.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/splash/splash_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/utils/auth_tools.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

import '../../helpers/fake_imsdk_manager.dart';

/// B-R5-1 认证与会话生命周期（PP-057 / PP-059）。
///
/// - PP-057：`validateAuth` 全链无 try/catch，DioException 抛出后只被
///   runZonedGuarded 记日志 → 冷启动断网时卡在「正在启动...」，无重试无超时。
/// - PP-059：刷新链路两处漏网（`_tryRefreshTokenInBackground` 与
///   `HttpService._attemptTokenRefresh`）直接 `parseUserFromToken` 覆盖全局 user
///   → 丢 avatar/phone；且后台刷新后未落盘新 token → refreshToken 到期即强制重登。
class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository({this.validateThrows = false, this.refreshSucceeds = true});

  bool validateThrows;
  bool refreshSucceeds;
  int refreshCalls = 0;

  @override
  Future<ApiResponse> validateToken(String accessToken) async {
    if (validateThrows) {
      throw Exception('模拟断网：SocketException');
    }
    return ApiResponse(code: 1);
  }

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
  Future<Map<String, dynamic>> register(RegisterRequest request) async => {};

  @override
  Future<Map<String, dynamic>> login(LoginRequest request) async => {};

  @override
  Future<Map<String, dynamic>> logout(String accessToken, String userId) async => {};
}

void main() {
  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: RouterName.login,
            page: () => const Scaffold(body: Text('login-page')),
          ),
          GetPage(
            name: RouterName.home,
            page: () => const Scaffold(body: Text('home-page')),
          ),
        ],
        home: const Scaffold(body: Text('splash-home')),
      ),
    );
  }

  group('PP-057 冷启动校验失败不得卡死', () {
    testWidgets('validateToken 抛异常时 validateAuth 正常返回并降级到登录页', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpApp(tester);
      Get.put(AppData());
      Get.put<IMSDKManager>(FakeIMSDKManager());
      await AuthTools.saveAuthState(
        user: User(id: 'u1', userName: 'okim'),
        accessToken: 'cached-access',
        refreshToken: 'cached-refresh',
      );
      final repo = _FakeAuthRepository(validateThrows: true);
      Get.put<AuthRepository>(repo);

      final logic = SplashLogic();

      // 关键：不得抛异常、不得挂起（超时即视为卡死）
      await logic.validateAuth().timeout(
            const Duration(seconds: 5),
            onTimeout: () => fail('validateAuth 卡死：断网时未走到任何出路'),
          );
      await tester.pumpAndSettle();

      expect(
        Get.currentRoute,
        RouterName.login,
        reason: 'PP-057：启动校验失败必须落到可操作页面，不能停在启动页',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('异常降级不清除本地凭证（网络恢复后仍可自动登录）', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpApp(tester);
      Get.put(AppData());
      Get.put<IMSDKManager>(FakeIMSDKManager());
      await AuthTools.saveAuthState(
        user: User(id: 'u1', userName: 'okim'),
        accessToken: 'cached-access',
        refreshToken: 'cached-refresh',
      );
      Get.put<AuthRepository>(_FakeAuthRepository(validateThrows: true));

      await SplashLogic().validateAuth().timeout(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      final saved = await AuthTools.loadAuthState();
      expect(
        saved.refreshToken,
        'cached-refresh',
        reason: 'PP-057：网络异常不等于凭证失效，不得顺手清掉本地凭证',
      );
    });
  });

  group('PP-059 刷新链路保留用户字段并落盘', () {
    testWidgets('后台刷新：保留缓存头像 + 新 token 落盘', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpApp(tester);
      final appData = AppData();
      Get.put(appData);
      Get.put<IMSDKManager>(FakeIMSDKManager());

      // 模拟冷启动后的全局状态：user 来自缓存（含头像）
      appData.setAuthState(
        user: User(id: 'u1', userName: 'okim', avatar: 'http://x/old.png'),
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );

      final repo = _FakeAuthRepository();
      await SplashLogic().tryRefreshTokenInBackground(repo, 'old-refresh');

      expect(
        appData.user.value.avatar,
        'http://x/old.png',
        reason: 'PP-059：JWT 无 avatar claim，后台刷新覆盖 user 会让头像变 null',
      );

      final saved = await AuthTools.loadAuthState();
      expect(
        saved.accessToken,
        'new-access-token',
        reason: 'PP-059：刷新得到的新 token 必须落盘（否则冷启动每次都要刷、refreshToken 到期即强制重登）',
      );
      expect(saved.refreshToken, 'new-refresh-token');
    });

    testWidgets('后台刷新失败：不改动现有登录态', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpApp(tester);
      final appData = AppData();
      Get.put(appData);
      Get.put<IMSDKManager>(FakeIMSDKManager());
      appData.setAuthState(
        user: User(id: 'u1', userName: 'okim', avatar: 'http://x/old.png'),
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );

      await SplashLogic()
          .tryRefreshTokenInBackground(_FakeAuthRepository(refreshSucceeds: false), 'old-refresh');

      expect(appData.token.value, 'old-access');
      expect(appData.user.value.avatar, 'http://x/old.png');
    });
  });

  group('CH7W-097 刷新后同步 SDK token', () {
    testWidgets('后台刷新成功 → SDK token 同步（上传/下载头共用）', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpApp(tester);
      final appData = AppData();
      Get.put(appData);
      Get.put<IMSDKManager>(FakeIMSDKManager());
      appData.setAuthState(
        user: User(id: 'u1', userName: 'okim', avatar: 'http://x/old.png'),
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );
      XZLLIMClient().updateToken('sdk-stale-token');

      await SplashLogic().tryRefreshTokenInBackground(_FakeAuthRepository(), 'old-refresh');

      expect(
        XZLLIMClient().debugToken,
        'new-access-token',
        reason: 'CH7W-097：后台刷新换新 token 后必须同步 SDK，'
            '否则冷启动后媒体上传仍带旧 token 被网关拒绝',
      );
    });
  });
}
