import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_flutter_client/repository/impl/auth_repository_impl.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/connectivity_services.dart';
import 'package:xzll_im_flutter_client/services/data_base_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/utils/auth_tools.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart' show XZLLIMClient;

/// 冷启动用户合并（CH7W-058）：缓存 user（登录/改头像时保存的完整信息，
/// 含 avatar/userName）优先；JWT 解析结果只在缓存缺失时兜底——JWT 没有
/// avatar claim，无条件覆盖会让每次重启后头像变 null（气泡显示首字母）。
User? mergeStartupUser(User? cached, User? fromToken) => cached ?? fromToken;

class SplashLogic extends GetxController {
  // 获取全局数据控制器
  AppData get _appData => Get.find<AppData>();

  @override
  void onReady() async {
    super.onReady();
    await initServices();
    await initRepository();
    await validateAuth();
  }

  /// 初始化服务
  Future<void> initServices() async {
    await Get.putAsync(() async => await SharedPreferences.getInstance());

    // AppData 和 IMSDKManager 已在 main.dart 中注册，这里不再重复注册
    // 只注册其他服务
    Get.put(ConnectivityServices());
    // ✅ 注册DataBaseService用于用户信息存储（与SDK的消息数据库分离）
    // SDK处理IM消息存储，DataBaseService处理用户个人信息存储
    Get.lazyPut(() => DataBaseService());
  }

  Future<void> initRepository() async {
    // PP-056 补钉：注册已上移 main.dart（fenix:true）——splash 路由被替换后
    // 这里的 lazyPut 会被回收，运行期拦截器拿不到仓储（真机实锤）。
  }

  ///校验认证状态
  ///
  /// PP-057：外层兜住一切异常与超时——原先 `validateToken` 的异常会逃逸到
  /// runZonedGuarded 只记日志，冷启动断网时页面卡在「正在启动...」，
  /// 既无重试也无超时，只能杀进程。
  Future<void> validateAuth() async {
    try {
      await _validateAuthInner().timeout(const Duration(seconds: 15));
    } catch (e, s) {
      error('❌ 启动校验异常（网络/服务不可达），降级到登录页并保留本地凭证: $e', s);
      // 不清本地凭证：网络异常不等于凭证失效，恢复网络后重启仍可自动登录
      Get.offAllNamed(RouterName.login);
    }
  }

  Future<void> _validateAuthInner() async {
    final AuthRepository repo = Get.find<AuthRepository>();
    final cacheAuthData = await AuthTools.loadAuthState();
    if (cacheAuthData.accessToken != null &&
        cacheAuthData.refreshToken != null) {
      info('📋 检查本地缓存的认证信息');

      // PP-140（保守实施）：冷启动固定两次认证往返（validate 失败后必然再 refresh）。
      // 方案结论是「先只加日志观测、不动登录主链路」——这里只测耗时，
      // 供后续判断这 ~300ms 是否值得为它冒改登录链路的风险。
      final validateStart = DateTime.now();
      var validateToken = await repo.validateToken(cacheAuthData.accessToken!);
      info(
        '⏱️ [PP-140] validateToken 耗时 ${DateTime.now().difference(validateStart).inMilliseconds}ms'
        '（success=${validateToken.success}）',
      );
      if (validateToken.success) {
        info('✅ token仍然有效，直接使用并刷新');
        // token仍然有效，使用当前token并尝试刷新获取新的
        _appData.setAuthState(
          accessToken: cacheAuthData.accessToken,
          refreshToken: cacheAuthData.refreshToken,
          // CH7W-058：缓存 user 优先（含头像），JWT 解析只兜底
          user: mergeStartupUser(
            cacheAuthData.user,
            AuthTools.parseUserFromToken(cacheAuthData.accessToken ?? ""),
          ),
        );

        // 连接IM服务器
        await _connectIMServer();

        // 可选：异步刷新token获取新的，但不影响当前登录状态
        // Web 端跳过：后台刷新会在服务端替换会话（等价同端互踢），恢复后的
        // 在途请求可能立刻撞 -23（2026-09-20 web 端实测）；等 token 过期走正常刷新链。
        if (!kIsWeb) {
          tryRefreshTokenInBackground(repo, cacheAuthData.refreshToken!);
        }
        Get.offAllNamed(RouterName.home);
      } else {
        info('⚠️ token已过期，尝试使用refreshToken自动刷新');
        // token过期，使用refreshToken刷新
        final refreshStart = DateTime.now();
        var refreshResponse = await repo.refreshToken(
          cacheAuthData.refreshToken!,
        );
        info(
          '⏱️ [PP-140] refreshToken 耗时 ${DateTime.now().difference(refreshStart).inMilliseconds}ms'
          '（success=${refreshResponse.success}）——与上一条 validate 相加即冷启动认证总耗时',
        );
        if (refreshResponse.success) {
          info('✅ token刷新成功，自动登录');
          _appData.setAuthState(
            accessToken: refreshResponse.data?.token,
            refreshToken: refreshResponse.data?.refreshToken,
            // CH7W-058：缓存 user 优先（含头像），JWT 解析只兜底
            user: mergeStartupUser(
              cacheAuthData.user,
              AuthTools.parseUserFromToken(refreshResponse.data?.token ?? ""),
            ),
          );
          // PP-059：刷新产物必须落盘——否则 App 被杀后 SP 仍是旧 refresh token，
          // 多端单会话设计下旧 token 一旦被新登录踢掉，恢复链路退化。
          await _appData.saveAuthState();

          // 连接IM服务器
          await _connectIMServer();

          Get.offAllNamed(RouterName.home);
        } else {
          error("❌ refreshToken也已过期，需要重新登录");
          await AuthTools.clearAuthState();
          // ✅ REQ-FIX-009: token 失效清状态路径同样断开 WS，避免残留僵尸连接
          IMSDKManager.to.disconnect();
          Get.offAllNamed(RouterName.login);
        }
      }
    } else {
      error('❌ 没有认证缓存，跳转到登录界面');
      await AuthTools.clearAuthState();
      // ✅ REQ-FIX-009: 清状态路径断开 WS，避免残留僵尸连接
      IMSDKManager.to.disconnect();
      Get.offAllNamed(RouterName.login);
    }
  }

  /// 连接IM服务器
  Future<void> _connectIMServer() async {
    try {
      if (IMSDKManager.to.isInitialized) {
        info('🔗 正在连接IM服务器...');
        await IMSDKManager.to.connect();
      } else {
        warning('⚠️ IMSDKManager未初始化，跳过IM连接');
      }
    } catch (e, s) {
      error('❌ IM服务器连接失败: $e', s);
    }
  }

  /// 后台异步刷新token（不影响当前登录状态）
  @visibleForTesting
  Future<void> tryRefreshTokenInBackground(
    AuthRepository repo,
    String refreshToken,
  ) async {
    try {
      var refreshResponse = await repo.refreshToken(refreshToken);
      if (refreshResponse.success) {
        info('🔄 后台刷新token成功，更新缓存');
        final current = _appData.user.value;
        _appData.setAuthState(
          accessToken: refreshResponse.data?.token,
          refreshToken: refreshResponse.data?.refreshToken,
          // PP-059：与冷启动分支一致走 mergeStartupUser——JWT 没有 avatar/phone
          // claim，无条件覆盖会让头像变 null（气泡回落首字母）并跨重启持续。
          user: mergeStartupUser(
            current.id.isEmpty ? null : current,
            AuthTools.parseUserFromToken(refreshResponse.data?.token ?? ""),
          ),
        );
        // PP-059：刷新得到的新 token 必须落盘，否则本地预存 access token 被
        // 服务端刷新删掉后每次冷启动都要再刷、refreshToken 到期即被强制重登。
        await _appData.saveAuthState();
        // CH7W-097：后台刷新换新 token 后同步给 SDK（同拦截器刷新），否则
        // 冷启动连接用的还是旧 token，媒体上传会被网关拒绝。
        XZLLIMClient().updateToken(refreshResponse.data?.token ?? '');
      } else {
        info('⚠️ 后台刷新token失败，但不影响当前登录状态');
      }
    } catch (e, s) {
      info('⚠️ 后台刷新token异常: $e');
    }
  }
}
