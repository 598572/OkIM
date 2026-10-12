import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:get/get.dart' hide Response;
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/network/token_invalid.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/splash/splash_logic.dart' show mergeStartupUser;
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/utils/auth_tools.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart' show XZLLIMClient;

///2025/9/26
///kurban
///
/// PP-056：Dio 栈补齐「token 失效(-13) → 刷新 → 重试 / 回登录页」。
/// 此前 onError 只有一行 super，Dio 栈（好友/社交/设备/通话/收藏）在 token
/// 失效后既不刷新也不引导重登，用户只看到服务端原始 msg 或「网络异常」。
///
/// 注意网关是以 **HTTP 200 + body.code == -13** 返回失效（见
/// im-gateway/RestAuthenticationEntryPoint），所以 onResponse 与 onError 都要判。
class AuthInterceptor extends Interceptor {
  AuthInterceptor({Dio? dio}) : _dio = dio;

  /// 用于重试原请求；由 DioClient 在构造时注入自己的实例。
  final Dio? _dio;

  /// 重试标记：同一条请求只允许因 token 失效重试一次，避免死循环。
  static const String _retriedFlag = 'xzll_auth_retried';

  /// 测试隔离：重置刷新失败冷却状态。DioClient 单例的拦截器实例跨用例存活，
  /// 「刷新失败」用例置位的 `_refreshFailedAt` 会冷却掉后续用例的刷新，
  /// 必须在每个依赖刷新链路的用例前清一次。
  @visibleForTesting
  void resetRefreshFailureForTest() {
    _refreshFailedAt = null;
  }

  /// 刷新进行中标志：刷新请求自身也可能返回 -13，用它挡住递归。
  bool _refreshing = false;

  /// 刷新失败冷却截止时间：避免每个并发请求都各触发一次刷新。
  DateTime? _refreshFailedAt;
  static const Duration _refreshCooldown = Duration(seconds: 30);

  /// 回登录页流程进行中标记（PP-056 补钉，2026-09-20）：
  /// 多个并发失效响应此前会各自执行一次「清态 + offAllNamed(login)」，
  /// 重复路由替换把登录页重建多次，可见页绑到已 dispose 的 TextEditingController
  /// → 输入即红屏（真机实锤）。并发只允许第一次执行。
  bool _fallbackInProgress = false;

  // ✅ 延迟获取 AppData，避免在 Web 端初始化时 AppData 还未注册
  // Web 端的初始化顺序与 App 端不同，可能在 SplashPage 之前就创建 DioClient
  AppData get appData => Get.find<AppData>();

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (appData.token.value.isNotEmpty) {
      options.headers['Authorization'] = "Bearer ${appData.token.value}";
    }

    // ✅ 调试：打印实际发送的请求头（仅对登录请求）
    if (options.path.contains('/oauth/token')) {
      info('🔍 [登录请求调试] 实际发送的请求头:');
      options.headers.forEach((key, value) {
        info('   $key: $value');
      });
      info('🔍 [登录请求调试] 请求URL: ${options.uri}');
      info('🔍 [登录请求调试] 请求方法: ${options.method}');
      if (options.data != null) {
        info('🔍 [登录请求调试] 请求数据: ${options.data}');
        info('🔍 [登录请求调试] 数据类型: ${options.data.runtimeType}');
      }
    }

    super.onRequest(options, handler);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) async {
    // 网关以 HTTP 200 + code:-13 返回 token 失效，Dio 视其为成功 → 必须在此拦截
    if (!isTokenInvalidResponse(response.data)) {
      return super.onResponse(response, handler);
    }

    final retried = await _refreshAndRetry(response.requestOptions);
    if (retried != null) {
      return handler.resolve(retried);
    }
    // 无法重试（写操作防重放 / 刷新失败）→ 交回上层按 code 提示
    return super.onResponse(response, handler);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    if (!isDioTokenInvalid(err)) {
      return super.onError(err, handler);
    }

    final retried = await _refreshAndRetry(err.requestOptions);
    if (retried != null) {
      return handler.resolve(retried);
    }
    return super.onError(err, handler);
  }

  /// 刷新 token 后重试原请求；返回 null 表示「不重试，交回上层」。
  Future<Response?> _refreshAndRetry(RequestOptions options) async {
    if (options.extra[_retriedFlag] == true) {
      warning('⚠️ [Dio] token 失效但该请求已重试过，放弃: ${options.uri}');
      return null;
    }
    if (_refreshing) {
      // 刷新请求自己拿到 -13：不再套娃
      return null;
    }
    final failedAt = _refreshFailedAt;
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < _refreshCooldown) {
      return null;
    }

    final refreshed = await _tryRefreshToken();
    if (!refreshed) {
      await _fallbackToLogin();
      return null;
    }

    // 写操作不重试（防重放，与 HttpService 的 canRetryAfterTokenRefresh 同策略）
    if (!canRetryAfterTokenRefresh(options.method)) {
      info('⚠️ [Dio] token 已刷新，但 ${options.method} 属写操作，不自动重试（防重放）: ${options.uri}');
      return null;
    }

    final dio = _dio;
    if (dio == null) {
      warning('⚠️ [Dio] 拦截器未注入 Dio 实例，无法重试原请求');
      return null;
    }

    options.extra[_retriedFlag] = true;
    if (appData.token.value.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer ${appData.token.value}';
    }
    info('🔄 [Dio] token 刷新成功，重试原请求: ${options.uri}');
    return dio.fetch(options);
  }

  /// 刷新 token（与冷启动分支同源：保留用户字段 + 落盘）。
  Future<bool> _tryRefreshToken() async {
    if (appData.refreshToken.value.isEmpty) {
      error('❌ [Dio] 没有 refreshToken，无法刷新，需重新登录');
      _refreshFailedAt = DateTime.now();
      return false;
    }
    if (!Get.isRegistered<AuthRepository>()) {
      warning('⚠️ [Dio] AuthRepository 未注册，跳过刷新');
      _refreshFailedAt = DateTime.now();
      return false;
    }

    _refreshing = true;
    try {
      final refreshed = await Get.find<AuthRepository>()
          .refreshToken(appData.refreshToken.value);
      if (!refreshed.success) {
        error('❌ [Dio] refreshToken 已过期: ${refreshed.message}');
        _refreshFailedAt = DateTime.now();
        return false;
      }

      // PP-059：JWT 无 avatar/phone claim，必须走 mergeStartupUser 而非整体覆盖
      final current = appData.user.value;
      appData.setAuthState(
        accessToken: refreshed.data?.token,
        refreshToken: refreshed.data?.refreshToken,
        user: mergeStartupUser(
          current.id.isEmpty ? null : current,
          AuthTools.parseUserFromToken(refreshed.data?.token ?? ''),
        ),
      );
      await appData.saveAuthState();
      // CH7W-097：刷新换新 token 后同步给 SDK——uploadMedia/媒体下载头读的是
      // SDK connect 时的 `_token`，不同步则媒体上传带旧 token 被网关拒绝（401）。
      XZLLIMClient().updateToken(refreshed.data?.token ?? '');
      _refreshFailedAt = null;
      _fallbackInProgress = false;
      info('✅ [Dio] token 刷新成功');
      return true;
    } catch (e, s) {
      error('❌ [Dio] token 刷新异常: $e', s);
      _refreshFailedAt = DateTime.now();
      return false;
    } finally {
      _refreshing = false;
    }
  }

  /// 刷新失败：清本地登录态并回登录页（与 HttpService 同款兜底）。
  ///
  /// 注意：`Get.offAllNamed` 不 await——路由切换要等一帧才完成，
  /// 若在此 await 会把整条请求链卡住（HttpService 同样是不 await 的写法）。
  Future<void> _fallbackToLogin() async {
    // PP-056 补钉（2026-09-20 真机红屏实锤）：登录页未登录状态下，
    // 位置上报等无凭证请求拿到 -13/-23 也会走到这里——若再 offAllNamed(login)
    // 会把登录页路由重建，可见输入框绑到已 dispose 的 TextEditingController，
    // 用户一输入即红屏。已在登录页时无事可做，直接跳过。
    if (Get.currentRoute == RouterName.login) {
      info('⏭️ [Dio] 已在登录页，跳过重复回退');
      return;
    }
    if (_fallbackInProgress) {
      info('⏭️ [Dio] 已在回登录页流程中，跳过重复清态/跳转');
      return;
    }
    _fallbackInProgress = true;
    error('❌ [Dio] token 刷新失败，清本地登录态并跳转登录页');
    await appData.clearLocalAuthState();
    // REQ-FIX-009 同款：认证状态与长连接联动——不清连接的话，
    // 凭证已清但 WebSocket 仍以失效身份收消息（冷启动路径已断开，此处补齐）
    try {
      IMSDKManager.to.disconnect();
    } catch (_) {
      // SDK 未初始化时忽略
    }
    Get.offAllNamed(RouterName.login);
  }
}
