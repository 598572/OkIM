import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_callbacks.dart';

import '../fakes/sdk_test_harness.dart';

/// SEC-31: WS 重连失败后的 token 自动刷新路径。
///
/// 背景：token 失效后 SDK 重连分支只会用同一个失效 _token 无脑重试
/// （`_scheduleReconnect`），HTTP 层的 refresh（auth_interceptor）仅在
/// "有 HTTP 请求返回 401" 时触发——纯 IM 场景永远等不到 → 死循环失败
/// 重连打爆服务端 IP 锁计数（round 7 实测：旧 token 每 2s 重连循环）。
///
/// 修复语义：
/// - 重连失败 → 冷却期外先用 _refreshToken 换新 token → updateToken →
///   重置退避立即重连；
/// - 服务端明确拒绝（refreshToken 已失效）→ 停止自动重连 + 通知上层重新登录；
/// - 网络异常 → 冷却 30s + 按原退避继续（不误杀网络抖动场景）。
void main() {
  late TestSandbox s;
  late List<XZLLConnectionStatus> statusLog;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
    statusLog = [];
    s.client.connectionStatusStream.listen(statusLog.add);
  });

  test('SEC-31a: 重连失败 → refresh 成功 → 换新 token 立即重连（冷却内仅刷一次）',
      () async {
    await s.connectAs('1001');
    expect(s.client.debugToken, 'tok-1001');

    var refreshCalls = 0;
    String? refreshedWith;
    s.client.refreshTokenOverride = (rt) async {
      refreshCalls++;
      refreshedWith = rt;
      return const XZLLTokenRefreshOutcome(
          token: 'tok-new', refreshToken: 'rt-new');
    };

    // 模拟服务端断开 → onDone → 自动重连（真实 IO channel 连 localhost:0 必失败）
    s.channelOf('1001').simulateServerClose();

    // 首次重连延迟 1s + connect 失败 + refresh 链路
    await Future<void>.delayed(const Duration(seconds: 3));
    await s.pump();

    expect(refreshCalls, 1, reason: '重连失败后应触发一次 token 刷新');
    expect(refreshedWith, 'rt-1001', reason: '用 connect 时传入的 refreshToken 刷新');
    expect(s.client.debugToken, 'tok-new', reason: '新 token 应通过 updateToken 生效');

    // 冷却期内（30s）后续重连失败不应再次刷新
    await Future<void>.delayed(const Duration(seconds: 3));
    await s.pump();
    expect(refreshCalls, 1, reason: '30s 冷却内不得重复刷新（防刷新循环）');
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('SEC-31b: refreshToken 已失效（服务端明确拒绝）→ 停止重连 + tokenInvalid 通知',
      () async {
    await s.connectAs('1001');

    var tokenInvalidFired = 0;
    s.client.setTokenInvalidListener(() => tokenInvalidFired++);
    s.client.refreshTokenOverride = (rt) async => null; // 服务端明确拒绝

    s.channelOf('1001').simulateServerClose();
    await Future<void>.delayed(const Duration(seconds: 3));
    await s.pump();

    expect(tokenInvalidFired, 1, reason: 'refresh 被拒绝应通知上层引导重新登录');
    expect(s.client.connectionStatus, XZLLConnectionStatus.disconnected,
        reason: 'refreshToken 失效后不得继续自动重连');
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('SEC-31c: refresh 网络异常 → 不停机，按原退避继续重连', () async {
    await s.connectAs('1001');
    var tokenInvalidFired = 0;
    s.client.setTokenInvalidListener(() => tokenInvalidFired++);
    s.client.refreshTokenOverride = (rt) async => throw Exception('network down');

    s.channelOf('1001').simulateServerClose();
    await Future<void>.delayed(const Duration(seconds: 4));
    await s.pump();

    expect(tokenInvalidFired, 0,
        reason: '网络异常≠refreshToken 失效，不得触发放弃通知');
    expect(statusLog, contains(XZLLConnectionStatus.reconnecting),
        reason: '网络异常后重连循环应继续（状态机回到 reconnecting）');
  }, timeout: const Timeout(Duration(seconds: 30)));
}
