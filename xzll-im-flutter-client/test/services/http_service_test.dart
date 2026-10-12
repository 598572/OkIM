import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/services/http_service.dart';

/// REQ-FIX-006 错码修复：http_service 曾把 code==-200（服务端默认业务失败码）
/// 当 token 失效触发刷新+重试（写操作重放风险），真 token 失效码 -13
/// （服务端 AnswerCode.TOKEN_INVALID）反而不刷新。
/// 本组用例把「错码判定 + 刷新重试排除写操作」两条纯函数策略钉死。
void main() {
  group('isTokenInvalidResponse token 失效判定（错码修复）', () {
    test('code==-13 → 判定 token 失效', () {
      expect(isTokenInvalidResponse({'code': -13}), isTrue);
      expect(isTokenInvalidResponse({'code': -13, 'msg': '无效token'}), isTrue);
    });

    test('code==-200 业务失败 → 不是 token 失效（不再误触发刷新）', () {
      expect(isTokenInvalidResponse({'code': -200}), isFalse);
    });

    test('code==1 成功 → 不是 token 失效', () {
      expect(isTokenInvalidResponse({'code': 1}), isFalse);
    });

    test('-23 会话被踢（同端二次登录删旧会话，2026-09-20 实测）→ 判定 token 失效', () {
      // 旧断言「-23 不是 token 失效」已被实测证伪：签名有效但 Redis 会话条目
      // 被新登录删除时，网关返回的正是 -23「权限不足」。
      expect(isTokenInvalidResponse({'code': -23}), isTrue);
    });

    test('其他业务码（-200 等）→ 不是 token 失效', () {
      expect(isTokenInvalidResponse({'code': -200}), isFalse);
    });

    test('非 Map 响应体 → 不是 token 失效（不抛异常）', () {
      expect(isTokenInvalidResponse(null), isFalse);
      expect(isTokenInvalidResponse('ok'), isFalse);
      expect(isTokenInvalidResponse(<dynamic>[]), isFalse);
    });
  });

  group('canRetryAfterTokenRefresh 刷新重试策略（排除写操作防重放）', () {
    test('GET 读操作 → 允许刷新后重试', () {
      expect(canRetryAfterTokenRefresh('GET'), isTrue);
    });

    test('POST → 禁止重试（可能是写操作，有重放风险）', () {
      expect(canRetryAfterTokenRefresh('POST'), isFalse);
    });

    test('PUT → 禁止重试（写操作）', () {
      expect(canRetryAfterTokenRefresh('PUT'), isFalse);
    });

    test('DELETE → 禁止重试（写操作）', () {
      expect(canRetryAfterTokenRefresh('DELETE'), isFalse);
    });
  });
}
