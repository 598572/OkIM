import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

/// CH7W-097：客户端 token 刷新后必须能同步进 SDK。
///
/// 根因：SDK `_token` 固化于 connect()，客户端拦截器/后台刷新换新 token 后，
/// SDK 上传/下载认证头（uploadMedia/媒体下载）仍带 connect 时的旧 token
/// → 网关「Token验证失败」→ 图片消息上传 401、媒体气泡失败态。
/// 修复：新增 `updateToken` 同步入口；上传/下载/WS 认证头共用同一 `_token`。
void main() {
  setUp(() {
    // SDK 测试约定：单例有跨用例状态，每用例前 reset（xzll_im_client.dart reset() 文档）
    XZLLIMClient().reset();
  });

  test('updateToken 更新内部 token；空串忽略（CH7W-097）', () {
    final client = XZLLIMClient();
    client.updateToken('t1');
    expect(client.debugToken, 't1', reason: '更新后内部 token 应为新值');
    client.updateToken('t2');
    expect(client.debugToken, 't2', reason: '再次更新覆盖旧值');
    client.updateToken('');
    expect(client.debugToken, 't2', reason: '空串忽略，避免误清已连接会话的 token');
  });
}
