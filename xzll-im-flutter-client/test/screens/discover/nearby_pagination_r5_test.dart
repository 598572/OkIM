import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/social/nearby_user.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_controller.dart';

/// PP-012：附近的人此前无触底加载（最多只见首屏 20 人）。
/// 补监听有一个前置坑：服务端 Redis GEO 分支是「先按页截取、后过滤 24h 活跃」
/// （`DiscoveryServiceImpl` 的 `removeIf` 在 `subList` 之后），**中间页可能是空数组**——
/// 客户端若见空数组就 `hasMore=false`，直接补触底会中途断流。
NearbyUser _user(String id) =>
    NearbyUser(userId: 'u$id', nickname: '用户$id', distance: 1.0);

void main() {
  group('shouldKeepPagingAfterEmptyPage（纯函数）', () {
    test('首次空页 → 继续翻（可能是被活跃过滤挖空的中间页）', () {
      expect(shouldKeepPagingAfterEmptyPage(1, 3), isTrue);
    });

    test('连续空页未达上界 → 继续翻', () {
      expect(shouldKeepPagingAfterEmptyPage(2, 3), isTrue);
    });

    test('连续空页达上界 → 收手，判定到底', () {
      expect(shouldKeepPagingAfterEmptyPage(3, 3), isFalse);
    });

    test('上界非法 → 不继续（防御）', () {
      expect(shouldKeepPagingAfterEmptyPage(1, 0), isFalse);
    });
  });

  group('NearbyController 分页行为', () {
    NearbyController buildController(
      List<NearbyUser> Function(int page) pageBuilder,
      List<int> requestedPages,
    ) {
      return NearbyController(
        locationProvider: () async => (lng: 1.0, lat: 2.0),
        reporter: (_, _) async => true,
        lastKnownProvider: () async => null,
        fetcher:
            ({
              required double? longitude,
              required double? latitude,
              required double distance,
              required int page,
            }) async {
              requestedPages.add(page);
              return ApiResponse<List<NearbyUser>>(
                code: 1,
                data: pageBuilder(page),
              );
            },
      );
    }

    test('中间页空数组 → 继续翻页而非判定到底', () async {
      final pages = <int>[];
      // 第 1 页有数据、第 2 页被活跃过滤挖空、第 3 页又有数据
      final controller = buildController((page) {
        if (page == 1) return List.generate(20, (i) => _user('1$i'));
        if (page == 2) return [];
        return List.generate(5, (i) => _user('3$i'));
      }, pages);

      await controller.loadUsers(); // 第 1 页：有数据
      expect(pages, [1]);

      await controller.loadUsers(); // 第 2 页为空 → 应跳过继续翻到第 3 页
      expect(pages, [1, 2, 3], reason: 'PP-012：空页不得当成到底，应继续往后翻');
      expect(controller.users.length, 25, reason: '第 3 页数据应被追加');
      expect(controller.currentPage.value, 4);
    });

    test('连续空页达上界 → 判定到底，不再无限翻', () async {
      final pages = <int>[];
      final controller = buildController((page) => <NearbyUser>[], pages);

      await controller.loadUsers();

      expect(
        pages.length,
        NearbyController.kMaxEmptyPageSkips,
        reason: '连续空页到达上界即收手，避免无限请求',
      );
      expect(controller.hasMore.value, isFalse);
    });

    test('hasMore=false 后不再发请求', () async {
      final pages = <int>[];
      final controller = buildController((page) => <NearbyUser>[], pages);

      await controller.loadUsers();
      final afterFirst = pages.length;
      await controller.loadUsers();

      expect(pages.length, afterFirst, reason: '到底之后不得重复请求');
    });
  });
}
