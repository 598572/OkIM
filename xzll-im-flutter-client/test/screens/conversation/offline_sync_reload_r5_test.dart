import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';

/// PP-141：会话列表被重复触发加载。
///
/// 真机日志显示一次冷启动内 `📥 开始加载会话列表` 出现**两次**：
/// `+1.53s` 由 onInit 触发；`+9.63s` 由 SDK 的「离线消息同步完成」再触发
/// （`imsdk_manager._onOfflineSyncComplete` 原样调用 `loadConversations()`，无任何条件）。
///
/// 离线同步本身会遍历**所有本地会话逐个拉历史**，它完成后的这次全量重载在
/// 「刚加载过」的场景下是纯浪费：成功时多一轮请求，服务端不可用时把失败又重试一遍。
void main() {
  group('shouldReloadAfterOfflineSync（纯函数）', () {
    final now = DateTime(2026, 9, 17, 10, 40, 0);

    test('刚成功加载过（3 秒内）→ 不重载', () {
      expect(
        shouldReloadAfterOfflineSync(
          lastLoadedAt: now.subtract(const Duration(seconds: 3)),
          now: now,
          isLoading: false,
        ),
        isFalse,
        reason: 'PP-141：冷启动刚加载完，同步完成不该再全量重拉一次',
      );
    });

    test('距上次成功加载较久（10 秒）→ 重载', () {
      expect(
        shouldReloadAfterOfflineSync(
          lastLoadedAt: now.subtract(const Duration(seconds: 10)),
          now: now,
          isLoading: false,
        ),
        isTrue,
        reason: '隔得久了，同步可能带来新消息，需要刷新',
      );
    });

    test('有加载在途 → 不叠加请求（等它在途结果）', () {
      expect(
        shouldReloadAfterOfflineSync(
          lastLoadedAt: null,
          now: now,
          isLoading: true,
        ),
        isFalse,
      );
    });

    test('从未成功加载过 → 重载（首次要有数据）', () {
      expect(
        shouldReloadAfterOfflineSync(
          lastLoadedAt: null,
          now: now,
          isLoading: false,
        ),
        isTrue,
      );
    });

    test('窗口边界：正好 5 秒 → 允许重载', () {
      expect(
        shouldReloadAfterOfflineSync(
          lastLoadedAt: now.subtract(const Duration(seconds: 5)),
          now: now,
          isLoading: false,
        ),
        isTrue,
      );
    });
  });
}
