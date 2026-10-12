import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/social/nearby_user.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_controller.dart';

/// PP-084：附近的人「切档 / 下拉刷新」与在途请求的竞态。
///
/// `loadUsers()` 顶部的 `if (isLoading.value || !hasMore.value) return;`
/// 本是为**触底翻页去重**（`nearby_view` 的 ScrollEnd 监听会重复触发）而设，
/// 但 `switchDistance` / `refresh` 走的是**重置语义**：先 `users.clear()` + `currentPage(1)`，
/// 再 `await loadUsers()` —— 此刻若旧请求仍在途，新查询会被守卫**直接吞掉**（一个请求都不发），
/// 而旧请求返回后照常 `users.addAll(...)`。
///
/// 结果：chip 显示「5km」，列表却是 10km（且是旧分页切片）的数据。
/// 本项目实测网关延迟在秒级，窗口很大（首屏 10km 那条还可能连翻 3 页空页）。
NearbyUser _user(String id) =>
    NearbyUser(userId: 'u$id', nickname: '用户$id', distance: 1.0);

ApiResponse<List<NearbyUser>> _ok(List<NearbyUser> users) =>
    ApiResponse<List<NearbyUser>>(code: 1, data: users);

void main() {
  group('PP-084 附近的人：切档/刷新 与在途请求的竞态', () {
    test('切档时旧档位请求在途 → 旧结果作废，且必须真的发出新档位请求', () async {
      final calls = <({double distance, int page})>[];
      final firstPageGate = Completer<ApiResponse<List<NearbyUser>>>();

      final controller = NearbyController(
        locationProvider: () async => (lng: 1.0, lat: 2.0),
        reporter: (_, _) async => true,
        lastKnownProvider: () async => null,
        fetcher:
            ({
              required double? longitude,
              required double? latitude,
              required double distance,
              required int page,
            }) {
              calls.add((distance: distance, page: page));
              // 首屏（默认 10km）卡在网关不返回，模拟真实慢请求
              if (calls.length == 1) return firstPageGate.future;
              return Future.value(_ok([_user('5km')]));
            },
      );

      final first = controller.loadUsers(); // 10km 首屏在途
      await controller.switchDistance(5); // 用户此刻点「5km」

      firstPageGate.complete(_ok([_user('10km')])); // 旧请求姗姗来迟
      await first;

      expect(
        controller.users.map((u) => u.userId).toList(),
        ['u5km'],
        reason: 'PP-084：旧档位的结果不得写进列表（chip 是 5km，列表就不能是 10km）',
      );
      expect(
        calls.where((c) => c.distance == 5).length,
        1,
        reason: 'PP-084：切档必须真的发出新请求——原先被 isLoading 守卫吞掉，一个请求都没发',
      );
      expect(controller.distance.value, 5);
    });

    test('下拉刷新时旧请求在途 → 旧结果作废，不污染刷新后的列表', () async {
      final calls = <int>[];
      final gate = Completer<ApiResponse<List<NearbyUser>>>();

      final controller = NearbyController(
        locationProvider: () async => (lng: 1.0, lat: 2.0),
        reporter: (_, _) async => true,
        lastKnownProvider: () async => null,
        fetcher:
            ({
              required double? longitude,
              required double? latitude,
              required double distance,
              required int page,
            }) {
              calls.add(page);
              if (calls.length == 1) return gate.future;
              return Future.value(_ok([_user('fresh')]));
            },
      );

      final stale = controller.loadUsers();
      await controller.refresh();

      gate.complete(_ok([_user('stale')]));
      await stale;

      expect(
        controller.users.map((u) => u.userId).toList(),
        ['ufresh'],
        reason: 'PP-084：刷新后不得再被旧请求的结果追加',
      );
    });

    test('同一代次内重复触底 → 仍只发一次请求（翻页去重不得回退）', () async {
      var calls = 0;
      final gate = Completer<ApiResponse<List<NearbyUser>>>();

      final controller = NearbyController(
        locationProvider: () async => (lng: 1.0, lat: 2.0),
        reporter: (_, _) async => true,
        lastKnownProvider: () async => null,
        fetcher:
            ({
              required double? longitude,
              required double? latitude,
              required double distance,
              required int page,
            }) {
              calls++;
              return gate.future;
            },
      );

      final a = controller.loadUsers();
      final b = controller.loadUsers(); // ScrollEnd 重复触发
      gate.complete(_ok([_user('1')]));
      await Future.wait([a, b]);

      expect(calls, 1, reason: '同代次内的并发重入必须照旧被拦截，否则触底会重复请求');
    });
  });
}
