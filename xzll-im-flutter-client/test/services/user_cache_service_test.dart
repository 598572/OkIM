import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/services/user_cache_service.dart';

/// CH7W-052：用户资料缓存 TTL 时效判定。
/// 根因：缓存命中永不过期（_isExpired 恒 false）→ 好友改头像后，会话列表/聊天页
/// 走 batchGetUserInfo 缓存优先读，永远拿到旧头像（下拉刷新也救不回）。
/// 修复：缓存条目超过时效即视为 miss，触发回源刷新。
void main() {
  group('isUserCacheFresh（TTL 判定，注入 now 可测）', () {
    final now = DateTime(2026, 8, 27, 12, 0, 0);
    final freshAt = now.subtract(const Duration(minutes: 4)).millisecondsSinceEpoch;
    final staleAt = now.subtract(const Duration(minutes: 6)).millisecondsSinceEpoch;

    test('4 分钟前写入（< 5min TTL）→ 新鲜，缓存命中', () {
      expect(isUserCacheFresh(freshAt, now: now), isTrue);
    });

    test('6 分钟前写入（> 5min TTL）→ 过期，回源刷新', () {
      expect(isUserCacheFresh(staleAt, now: now), isFalse);
    });

    test('刚好 5 分钟边界 → 过期（< 严格小于）', () {
      final boundaryAt = now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch;
      expect(isUserCacheFresh(boundaryAt, now: now), isFalse);
    });

    test('自定义 TTL（改头像后场景用更长窗口）', () {
      final customTtl = const Duration(minutes: 10);
      final at = now.subtract(const Duration(minutes: 8)).millisecondsSinceEpoch;
      expect(isUserCacheFresh(at, now: now, ttl: customTtl), isTrue);
    });

    test('负值/零值（时钟异常）→ 视为过期', () {
      expect(isUserCacheFresh(0, now: now), isFalse);
    });
  });
}
