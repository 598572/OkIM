import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';

/// PP-144：用户信息缓存的命中判据过严（要求「必须有头像」）。
///
/// 原实现：`hasHeadImage` 为假时该用户既**不用缓存**、又进 `missingUserIds` 回源。
/// 两个后果：
/// 1. 没设头像的好友，**缓存里的昵称也被丢弃** —— 回源一旦失败，昵称/头像全空；
/// 2. 这类用户每次冷启动都触发一轮批量回源。
///
/// 本组用例钉住「先用缓存、再决定要不要刷新」与「是否用缓存」解耦。
void main() {
  group('decideUserCacheUsage（纯函数）', () {
    test('无缓存 → 不用缓存，需回源', () {
      final d = decideUserCacheUsage(hasCache: false, hasAvatar: false);
      expect(d.useCache, isFalse);
      expect(d.needsRefresh, isTrue);
    });

    test('有缓存但无头像 → **仍用缓存**（昵称立即可用），同时标记需刷新', () {
      final d = decideUserCacheUsage(hasCache: true, hasAvatar: false);
      expect(d.useCache, isTrue, reason: 'PP-144：没设头像不代表昵称也不可用——原实现把整条缓存都丢了');
      expect(d.needsRefresh, isTrue, reason: '头像仍要补，保留 CH7W-052 的意图');
    });

    test('有缓存且有头像 → 用缓存，无需刷新', () {
      final d = decideUserCacheUsage(hasCache: true, hasAvatar: true);
      expect(d.useCache, isTrue);
      expect(d.needsRefresh, isFalse);
    });

    test('无缓存但声称有头像（防御）→ 不用缓存，需回源', () {
      final d = decideUserCacheUsage(hasCache: false, hasAvatar: true);
      expect(d.useCache, isFalse);
      expect(d.needsRefresh, isTrue);
    });
  });
}
