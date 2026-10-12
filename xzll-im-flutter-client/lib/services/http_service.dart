import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/splash/splash_logic.dart'
    show mergeStartupUser;
import 'package:xzll_im_flutter_client/utils/auth_tools.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart' show XZLLIMClient;

/// token 失效判定与刷新重试策略已上提到 `network/token_invalid.dart`（PP-056），
/// 与 Dio 栈共用同一处实现；此处 import + re-export，
/// 既供本文件使用，也保持既有调用方与测试的导入路径不变。
import 'package:xzll_im_flutter_client/network/token_invalid.dart';

export 'package:xzll_im_flutter_client/network/token_invalid.dart';

/// 统一网络超时（PP-142）。
///
/// 原先 HttpService 走 `http` 包**无任何超时** —— 会话列表接口挂起时
/// `loadConversations` 的 await 永不返回、`isLoading` 永不复位（finally 也到不了），
/// 首屏永久转圈。取值与 `user_api` 既有的 15s 保持一致，不新造口径。
const Duration kHttpTimeout = Duration(seconds: 15);

/// 通用HTTP服务，支持token自动刷新
class HttpService {
  static final HttpService _instance = HttpService._internal();
  factory HttpService() => _instance;

  /// 测试用：注入 client 与更短的超时，以便钉住 PP-142 的超时行为。
  /// （原实现直接用顶层 `http.post/http.get`，无法替身，也就无法测超时。）
  @visibleForTesting
  factory HttpService.forTest({
    required http.Client client,
    Duration timeout = kHttpTimeout,
  }) => HttpService._internal(client: client, timeout: timeout);

  HttpService._internal({http.Client? client, Duration? timeout})
    : _client = client ?? http.Client(),
      _timeout = timeout ?? kHttpTimeout;

  final http.Client _client;
  final Duration _timeout;

  AppData get _appData => Get.find<AppData>();

  /// 发送POST请求，支持token自动刷新
  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    bool enableTokenRefresh = true,
  }) async {
    // 合并授权头
    final requestHeaders = <String, String>{};
    requestHeaders.addAll(_appData.getAuthHeaders());
    if (headers != null) {
      requestHeaders.addAll(headers);
    }

    info('📤 HTTP POST: $url');

    // 发送请求（PP-142：加超时，避免首屏永久挂起）
    final response = await _client
        .post(url, headers: requestHeaders, body: body)
        .timeout(_timeout);

    info('📥 HTTP响应: ${response.statusCode}');

    // 检查是否需要token刷新（REQ-FIX-006：真失效码 -13，业务失败码 -200 不刷新）
    if (enableTokenRefresh && response.statusCode == 200) {
      try {
        final jsonData = jsonDecode(response.body);
        if (isTokenInvalidResponse(jsonData)) {
          if (!canRetryAfterTokenRefresh('POST')) {
            // POST 可能是写操作：刷新重试有重放风险，只记录告警并返回错误，
            // 由上层按 code 提示用户。
            error('⚠️ POST 返回 token 失效(-13)：疑似写操作，不自动刷新重试（防重放）: $url');
            return response;
          }
          info('🔄 检测到token过期，尝试自动刷新...');

          bool refreshed = await _attemptTokenRefresh();
          if (refreshed) {
            info('✅ token刷新成功，重试原请求');
            // 重新生成授权头
            final newHeaders = <String, String>{};
            newHeaders.addAll(_appData.getAuthHeaders());
            if (headers != null) {
              newHeaders.addAll(headers);
            }

            // 重试原请求
            return await _client
                .post(url, headers: newHeaders, body: body)
                .timeout(_timeout);
          } else {
            error('❌ token刷新失败，跳转到登录页面');
            await _appData.clearLocalAuthState();
            Get.offAllNamed(RouterName.login);
          }
        }
      } catch (e, s) {
        info('⚠️ 解析响应JSON失败: $e');
      }
    }

    return response;
  }

  /// 尝试刷新token
  Future<bool> _attemptTokenRefresh() async {
    try {
      if (_appData.refreshToken.value.isEmpty) {
        error('❌ 没有refreshToken，无法刷新');
        return false;
      }

      final AuthRepository repo = Get.find<AuthRepository>();
      final refreshResponse = await repo.refreshToken(
        _appData.refreshToken.value,
      );

      if (refreshResponse.success) {
        info('✅ token刷新成功');
        // PP-059：与冷启动分支一致走 mergeStartupUser——JWT 无 avatar/phone claim，
        // 无条件覆盖会让头像变 null 且被 saveAuthState 落盘、跨重启持续。
        final current = _appData.user.value;
        _appData.setAuthState(
          accessToken: refreshResponse.data?.token,
          refreshToken: refreshResponse.data?.refreshToken,
          user: mergeStartupUser(
            current.id.isEmpty ? null : current,
            AuthTools.parseUserFromToken(refreshResponse.data?.token ?? ""),
          ),
        );
        await _appData.saveAuthState();
        // CH7W-097（复核 P1）：第三条刷新成功路径——与拦截器/splash 一致把新
        // token 同步给 SDK，否则会话列表等热路径刷新后媒体上传仍带旧 token 401。
        XZLLIMClient().updateToken(refreshResponse.data?.token ?? '');
        return true;
      } else {
        error('❌ refreshToken已过期: ${refreshResponse.message}');
        return false;
      }
    } catch (e, s) {
      error('❌ token刷新异常: $e', s);
      return false;
    }
  }

  /// 发送GET请求，支持token自动刷新
  Future<http.Response> get(
    Uri url, {
    Map<String, String>? headers,
    bool enableTokenRefresh = true,
  }) async {
    // 合并授权头
    final requestHeaders = <String, String>{};
    requestHeaders.addAll(_appData.getAuthHeaders());
    if (headers != null) {
      requestHeaders.addAll(headers);
    }

    info('📤 HTTP GET: $url');

    // 发送请求（PP-142：加超时，避免首屏永久挂起）
    final response = await _client
        .get(url, headers: requestHeaders)
        .timeout(_timeout);

    info('📥 HTTP响应: ${response.statusCode}');

    // 检查是否需要token刷新（REQ-FIX-006：真失效码 -13，业务失败码 -200 不刷新）
    if (enableTokenRefresh && response.statusCode == 200) {
      try {
        final jsonData = jsonDecode(response.body);
        if (isTokenInvalidResponse(jsonData)) {
          if (!canRetryAfterTokenRefresh('GET')) {
            // 策略兜底：读操作默认允许刷新重试，此处仅在策略收紧时拦截。
            error('⚠️ GET 返回 token 失效(-13)但重试策略禁止刷新: $url');
            return response;
          }
          info('🔄 检测到token过期，尝试自动刷新...');

          bool refreshed = await _attemptTokenRefresh();
          if (refreshed) {
            info('✅ token刷新成功，重试原请求');
            // 重新生成授权头
            final newHeaders = <String, String>{};
            newHeaders.addAll(_appData.getAuthHeaders());
            if (headers != null) {
              newHeaders.addAll(headers);
            }

            // 重试原请求
            return await _client
                .get(url, headers: newHeaders)
                .timeout(_timeout);
          } else {
            error('❌ token刷新失败，跳转到登录页面');
            await _appData.clearLocalAuthState();
            Get.offAllNamed(RouterName.login);
          }
        }
      } catch (e, s) {
        info('⚠️ 解析响应JSON失败: $e');
      }
    }

    return response;
  }
}
