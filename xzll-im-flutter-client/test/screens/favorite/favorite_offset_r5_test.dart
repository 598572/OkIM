import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_list_logic.dart';

/// PP-089：收藏分页漏数据。
///
/// SDK 收藏分页是 offset 分页（`xzll_database_manager.getFavoriteMessages`）：
/// `SELECT * FROM messages WHERE isFavorite = 1 ORDER BY timestamp DESC LIMIT ? OFFSET ?`。
/// `_offset` 按「上一页实际取到几条」累加；用户在已加载窗口内**取消收藏**一条，
/// 该行离开结果集 → 其后所有行**整体前移一位**，而 `_offset` 没跟着回退 →
/// 下一页 OFFSET 正好跳过一条收藏（静默漏数据，重进收藏页才恢复）。
///
/// 触发需收藏数超过 _pageSize(50)，故留到现在才被发现。
void main() {
  group('PP-089 offsetAfterUnfavorite（纯函数）', () {
    test('满页后取消一条 → 偏移回退一位', () {
      expect(offsetAfterUnfavorite(50), 49);
    });

    test('只加载了一条后取消 → 回退到 0', () {
      expect(offsetAfterUnfavorite(1), 0);
    });

    test('尚未加载任何一页 → 保持 0，不出现负数', () {
      expect(offsetAfterUnfavorite(0), 0);
    });
  });

  group('PP-089 分页模拟', () {
    test('51 条收藏、取消第 5 条后再翻页 → 不重不漏', () {
      const pageSize = 50;
      var favorites = List.generate(51, (i) => 'm$i');
      var offset = 0;
      var loaded = <String>[];

      // 第一页
      loaded.addAll(favorites.skip(offset).take(pageSize));
      offset = loaded.length; // 50

      // 用户取消已加载窗口内的一条
      final removed = favorites[4];
      favorites = List.of(favorites)..remove(removed);
      loaded.remove(removed);
      offset = offsetAfterUnfavorite(offset);

      // 第二页
      loaded.addAll(favorites.skip(offset).take(pageSize));

      expect(loaded.toSet().length, loaded.length, reason: '不得重复加载同一条收藏');
      expect(
        loaded.length,
        favorites.length,
        reason: 'PP-089：修复前 _offset 未回退 → 下一页跳过一条，末尾这条收藏再也看不到',
      );
    });
  });
}
