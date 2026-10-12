import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/cache_keys.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/enum/divice_type.dart';
import 'package:xzll_im_flutter_client/utils/auth_tools.dart';

/// `AuthTools` 单测：
/// - `parseUserFromToken`：纯函数，覆盖正常 + 各异常分支。
/// - `loadAuthState` / `saveAuthState` / `clearAuthState`：走 SharedPreferences
///   官方 in-memory mock（`setMockInitialValues`），无需额外 mock 框架/IO。
///
/// 注意 JWT payload 字段是 snake_case（`user_name`），与 `User.fromJson` 的
/// camelCase（`userName`）不同——`parseUserFromToken` 手动构造 User，不读 .g.dart。
String _jwt(Map<String, dynamic> payload) {
  String part(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = part({'alg': 'HS256', 'typ': 'JWT'});
  return '$header.${part(payload)}.sig';
}

void main() {
  group('AuthTools.parseUserFromToken', () {
    test('完整 payload → User 字段全部填充', () {
      final token = _jwt({
        'id': 'u-123',
        'user_name': 'alice',
        'avatar': 'https://x/a.png',
        'phone': '13800000000',
        'sex': 2,
      });
      final u = AuthTools.parseUserFromToken(token);
      expect(u, isNotNull);
      expect(u!.id, 'u-123');
      expect(u.userName, 'alice');
      expect(u.avatar, 'https://x/a.png');
      expect(u.phone, '13800000000');
      expect(u.sex, 2);
    });

    test('sex 为数字字符串 → 经 tryParse 转 int', () {
      final token = _jwt({'id': '1', 'user_name': 'bob', 'sex': '1'});
      final u = AuthTools.parseUserFromToken(token);
      expect(u, isNotNull);
      expect(u!.sex, 1);
    });

    test('sex 为非数字字符串 → tryParse 失败，sex 为 null', () {
      final token = _jwt({'id': '1', 'user_name': 'b', 'sex': 'abc'});
      final u = AuthTools.parseUserFromToken(token);
      expect(u, isNotNull);
      expect(u!.sex, isNull);
    });

    test('payload 只有 sub（服务端真实 JWT 形态：无 user_name claim）→ userName 取 sub（CH7W-056 根因）', () {
      // 服务端 JwtTokenService 只塞 sub(登录账号)/id/authorities/device_type，
      // 没有 user_name → 修复前每次 token 解析 userName 恒空 → 冷启动用解析结果
      // 覆盖缓存后，二维码页「OkIM 号」显示为空
      final u = AuthTools.parseUserFromToken(_jwt({'id': 'u-1', 'sub': 'okim_001'}));
      expect(u, isNotNull);
      expect(u!.userName, 'okim_001');
    });

    test('payload 缺失可选字段 → null；缺失 id/userName → 空串', () {
      final u = AuthTools.parseUserFromToken(_jwt(<String, dynamic>{}));
      expect(u, isNotNull);
      expect(u!.id, '');
      expect(u.userName, '');
      expect(u.avatar, isNull);
      expect(u.phone, isNull);
      expect(u.sex, isNull);
    });

    test('空 token（仅 1 段）→ null', () {
      expect(AuthTools.parseUserFromToken(''), isNull);
    });

    test('两段 token → null', () {
      expect(AuthTools.parseUserFromToken('a.b'), isNull);
    });

    test('四段 token → null', () {
      expect(AuthTools.parseUserFromToken('a.b.c.d'), isNull);
    });

    test('payload 非 base64url 字符 → 捕获异常 → null', () {
      // '!' 不是 base64url 字母表字符，normalize/decode 抛错
      expect(AuthTools.parseUserFromToken('aaa.!!!.bbb'), isNull);
    });

    test('payload 是合法 base64 但非 JSON → 捕获异常 → null', () {
      final bad = base64Url.encode(utf8.encode('not json')).replaceAll('=', '');
      expect(AuthTools.parseUserFromToken('aaa.$bad.bbb'), isNull);
    });
  });

  group('AuthTools SharedPreferences 读写', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('loadAuthState 空存储 → 全 null + deviceType 默认 android', () async {
      final s = await AuthTools.loadAuthState();
      expect(s.user, isNull);
      expect(s.accessToken, isNull);
      expect(s.refreshToken, isNull);
      expect(s.deviceType, DeviceType.android.code);
    });

    test('saveAuthState 全量保存 → loadAuthState 读回', () async {
      final u = User(
        id: 'u1',
        userName: 'alice',
        phone: '138',
        sex: 2,
        avatar: 'a',
      );
      await AuthTools.saveAuthState(
        user: u,
        accessToken: 'AT',
        refreshToken: 'RT',
      );
      final s = await AuthTools.loadAuthState();
      expect(s.accessToken, 'AT');
      expect(s.refreshToken, 'RT');
      expect(s.user, isNotNull);
      expect(s.user!.id, 'u1');
      expect(s.user!.userName, 'alice');
      expect(s.user!.avatar, 'a');
    });

    test('saveAuthState 入参全 null → 不写，原值保留', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(CacheKeys.accessTokenKey, 'OLD');
      await AuthTools.saveAuthState(
        user: null,
        accessToken: null,
        refreshToken: null,
      );
      final s = await AuthTools.loadAuthState();
      expect(s.accessToken, 'OLD');
      expect(s.user, isNull);
    });

    test('clearAuthState → 清除全部 key', () async {
      await AuthTools.saveAuthState(
        user: User(id: 'u1', userName: 'alice'),
        accessToken: 'AT',
        refreshToken: 'RT',
      );
      await AuthTools.clearAuthState();
      final s = await AuthTools.loadAuthState();
      expect(s.user, isNull);
      expect(s.accessToken, isNull);
      expect(s.refreshToken, isNull);
    });

    test(
      'loadAuthState 遇损坏 user_info → 整体 catch 返回默认（含 token 为 null）',
      () async {
        // 注意：loadAuthState 的 try 包裹整个方法体，user 解析失败会令整条返回默认
        // 记录（accessToken 也回退为 null），而非保留已读到的 token。
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(CacheKeys.accessTokenKey, 'AT');
        await prefs.setString(CacheKeys.userInfoKey, '{not valid json');
        final s = await AuthTools.loadAuthState();
        expect(s.user, isNull);
        expect(s.accessToken, isNull);
        expect(s.deviceType, DeviceType.android.code);
      },
    );
  });
}
