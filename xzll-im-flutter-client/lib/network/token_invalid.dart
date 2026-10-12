import 'dart:convert';

import 'package:dio/dio.dart';

/// token 失效判定的唯一来源（PP-056）。
///
/// 本项目有两套 HTTP 栈：`http` 包（HttpService，仅会话列表与登录/刷新/登出）
/// 与 Dio（其余全部业务）。原先只有 http 栈实现了「-13 → 刷新 → 失败回登录页」，
/// Dio 栈完全放行 → 好友/社交/设备/通话/收藏在 token 失效后既不刷新也不引导重登。
/// 把判定与策略收敛到这里，两栈共用，避免第三套实现。

/// token 失效业务码：服务端 `AnswerCode.TOKEN_INVALID`（网关/鉴权返回 -13）。
/// 注意：-200 是服务端默认业务失败码，不是 token 失效，勿混用（REQ-FIX-006）。
const int kTokenInvalidCode = -13;

/// 会话被踢码（PP-056 补钉，2026-09-20 实测）：
/// 同端二次登录会删除旧会话的 Redis 条目（单会话设计），
/// 此后旧 token 请求被网关以 **-23「权限不足，无法访问接口」** 拒绝（HTTP 200）。
/// 网关对「签名有效但会话条目缺失」与「真实权限不足」返回同一码，
/// 客户端策略：GET 允许**一次**刷新重试（重试仍 -23 则原样透出，不循环不误伤写操作）。
const int kSessionKickedCode = -23;

/// 判定响应体是否表示 token 失效（[kTokenInvalidCode] 或 [kSessionKickedCode]）。
bool isTokenInvalidResponse(dynamic body) {
  if (body is! Map) return false;
  final code = body['code'];
  return code == kTokenInvalidCode || code == kSessionKickedCode;
}

/// 判定 token 失效后是否允许自动刷新重试（REQ-FIX-006）。
///
/// 写操作（POST/PUT/DELETE）不重试——刷新重试可能重放写请求；
/// 读操作（GET）重试安全。
bool canRetryAfterTokenRefresh(String method) {
  return method == 'GET';
}

/// 判定 Dio 异常是否属于 token 失效。
///
/// Dio 的响应体可能是已解析的 Map（json responseType），也可能是原始字符串
/// （plain/text responseType），两种都要认，否则同一失效码在不同服务上表现不一致。
bool isDioTokenInvalid(DioException err) {
  final data = err.response?.data;
  if (isTokenInvalidResponse(data)) return true;
  if (data is String && data.isNotEmpty) {
    try {
      return isTokenInvalidResponse(jsonDecode(data));
    } catch (_) {
      return false;
    }
  }
  return false;
}
