import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_flutter_client/repository/impl/auth_repository_impl.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/splash/splash_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../helpers/fake_imsdk_manager.dart';

/// REQ-FIX-009（改动点 1）：token 失效清状态路径同样必须断开 IM WebSocket。
///
/// 覆盖 splash_logic.validateAuth 的「无认证缓存」分支（refreshToken 过期分支
/// 与它共用同一行 disconnect，逻辑等价）。
void main() {
  testWidgets('无认证缓存：validateAuth 清状态路径调用 disconnect，无红屏', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: RouterName.login,
            page: () => const Scaffold(body: Text('login-page')),
          ),
        ],
        home: const Scaffold(body: Text('splash-home')),
      ),
    );

    Get.put(AppData());
    final fakeManager = FakeIMSDKManager();
    Get.put<IMSDKManager>(fakeManager);
    // 不 Get.put(logic)：GetX 注册会触发 onReady（内部又会调 validateAuth），
    // 这里直接构造并手动驱动 validateAuth，精确钉住单次调用行为。
    final logic = SplashLogic();
    Get.lazyPut<AuthRepository>(() => AuthRepositoryImpl());

    // 无认证缓存 → 清状态 → 必须断开 WS → 跳登录页
    await logic.validateAuth();
    await tester.pumpAndSettle();

    expect(fakeManager.disconnectCalls, 1,
        reason: 'token 失效清状态路径必须断开 WS，避免残留连接');
    expect(tester.takeException(), isNull); // 全程无红屏
  });

  group('mergeStartupUser（CH7W-058：冷启动保留缓存头像）', () {
    test('缓存 user 优先（JWT 无 avatar claim，覆盖会丢头像）', () {
      final cached =
          User(id: 'u1', userName: 'okim', avatar: 'http://x/new.png');
      final fromToken = User(id: 'u1', userName: 'okim');
      final u = mergeStartupUser(cached, fromToken);
      expect(u, same(cached));
      expect(u!.avatar, 'http://x/new.png');
      expect(u.userName, 'okim');
    });

    test('缓存缺失 → JWT 解析结果兜底', () {
      final fromToken = User(id: 'u1', userName: 'okim');
      final u = mergeStartupUser(null, fromToken);
      expect(u, same(fromToken));
      expect(u!.userName, 'okim');
    });

    test('缓存与 JWT 都缺失 → null', () {
      expect(mergeStartupUser(null, null), isNull);
    });
  });
}
