import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/models/social/post_like.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_view.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// B-R5-6：朋友圈刷新污染与详情页收口。
///
/// CH7W-054 残余（方案实锤）：
/// ① 触底在途时下拉刷新，refresh 的 loadPosts 被 `isLoading` 守卫**整个吞掉**
///    （世代号虽自增、请求却一个都不发）→ 在途旧响应被作废 → 本次刷新零落地，
///    而页码已被重置为 1 → 下次触底以 page=1 请求 → `currentPage==1` 走 assignAll
///    整表替换 → **第 2..N 页整段丢失**。
/// ② 删除失败回滚 `_restorePost` 按旧下标 clamp 插回 → 列表被刷新整表替换后
///    回滚错位。
///
/// PP-016：详情页 toggleLike 全函数无 loadLikes → 点赞后点赞墙不出现自己，需退出重进。
/// PP-017：详情页 AppBar 无任何 actions，deletePost 是死代码——「我的动态」
/// 长按可删、详情页不行。
class _MockSocialService extends Mock implements SocialService {}

class _StubDetail extends PostDetailController {
  _StubDetail({required super.service});

  @override
  // ignore: must_call_super
  void onInit() {} // 跳过网络加载，测试手动注入数据
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => Get.reset());
  tearDown(() => Get.reset());

  Post p(String id, {String userId = 'u1'}) =>
      Post(id: id, userId: userId, content: '动态$id', nickname: '张三');

  ApiResponse<Map<String, dynamic>> page(List<Post> records) =>
      ApiResponse.success({
        'records': records.map((e) => e.toJson()).toList(),
        'total': records.length,
      });

  group('CH7W-054 残余：刷新必须真的发出', () {
    test('触底在途时下拉刷新 → 必须发出新的第 1 页请求并落地', () async {
      final m = _MockSocialService();
      final c = PostListController(service: m);

      final page1c = Completer<ApiResponse<Map<String, dynamic>>>();
      when(() => m.getPostList(circleId: any(named: 'circleId'), page: 1))
          .thenAnswer((_) => page1c.future);
      final page2c = Completer<ApiResponse<Map<String, dynamic>>>();
      when(() => m.getPostList(circleId: any(named: 'circleId'), page: 2))
          .thenAnswer((_) => page2c.future);

      // 首屏第 1 页完成
      final f1 = c.loadPosts();
      page1c.complete(page([p('p1'), p('p2')]));
      await f1;
      expect(c.posts.length, 2);

      // 触底第 2 页在途
      final f2 = c.loadPosts();
      expect(c.isLoading.value, isTrue);

      // 下拉刷新：必须发出新的第 1 页请求（修复前被 isLoading 守卫吞掉，一次都不发）
      final page1Refresh = Completer<ApiResponse<Map<String, dynamic>>>();
      when(() => m.getPostList(circleId: any(named: 'circleId'), page: 1))
          .thenAnswer((_) => page1Refresh.future);

      final rf = c.refresh();
      await Future.delayed(Duration.zero); // 让刷新请求挂起
      expect(
        c.isLoading.value,
        isTrue,
        reason: '刷新的请求必须在途（修复前 refresh 直接返回，什么都没发）',
      );

      page1Refresh.complete(page([p('p1'), p('p2'), p('n3')]));
      await rf;
      expect(
        c.posts.map((e) => e.id),
        contains('n3'),
        reason: 'CH7W-054：刷新必须把最新第 1 页落进列表',
      );

      // 旧的第 2 页响应迟到 → 不得落盘
      page2c.complete(page([p('stale')]));
      await f2;
      expect(
        c.posts.map((e) => e.id),
        isNot(contains('stale')),
        reason: 'CH7W-054：在途旧页响应必须被作废',
      );

      c.onClose();
    });

    test('同代次内重复触底 → 仍只发一次请求（翻页去重不得回退）', () async {
      var calls = 0;
      final gate = Completer<ApiResponse<Map<String, dynamic>>>();
      final m = _MockSocialService();
      when(() => m.getPostList(
              circleId: any(named: 'circleId'), page: any(named: 'page')))
          .thenAnswer((_) {
        calls++;
        return gate.future;
      });

      final c = PostListController(service: m);
      final a = c.loadPosts();
      final b = c.loadPosts();
      gate.complete(page([p('x')]));
      await Future.wait([a, b]);

      expect(calls, 1, reason: '同代次内的并发重入必须照旧被拦截');
      c.onClose();
    });

    test('刷新落地后触底 → 追加第 2 页而非整表替换', () async {
      final m = _MockSocialService();
      final c = PostListController(service: m);

      when(() => m.getPostList(circleId: any(named: 'circleId'), page: 1))
          .thenAnswer((_) async => page([p('p1')]));
      when(() => m.getPostList(circleId: any(named: 'circleId'), page: 2))
          .thenAnswer((_) async => page([p('p2')]));

      await c.refresh();
      expect(c.posts.map((e) => e.id), ['p1']);
      expect(c.currentPage.value, 2);

      await c.loadPosts();
      expect(
        c.posts.map((e) => e.id),
        ['p1', 'p2'],
        reason: '刷新后的触底必须是追加（currentPage==1 走 assignAll 的语义只属于刷新）',
      );

      c.onClose();
    });
  });

  group('CH7W-054 残余：删除失败回滚保序', () {
    test('在途删除期间列表被整表替换 → 回滚按原顺序插回（不错位）', () async {
      final m = _MockSocialService();
      final c = PostListController(service: m);
      c.posts.addAll([p('p1'), p('p2'), p('p3')]);

      final gate = Completer<ApiResponse<bool>>();
      when(() => m.deletePost('p2')).thenAnswer((_) => gate.future);

      final f = c.deleteAt(1); // 删 p2
      await Future.delayed(Duration.zero); // 让请求挂起
      c.posts.assignAll([p('p3'), p('p4')]); // 期间刷新整表替换

      gate.complete(ApiResponse.error('删除失败'));
      await f;

      expect(
        c.posts.map((e) => e.id).toList(),
        ['p2', 'p3', 'p4'],
        reason: 'CH7W-054：p2 原本在 p3 之前，回滚后必须还在 p3 之前（原实现按旧下标插到 p3 后）',
      );
      c.onClose();
    });
  });

  group('PP-016 详情页点赞墙即时刷新', () {
    test('toggleLike 成功 → 重新拉取点赞名单（getPostLikes）', () async {
      Get.put<AppData>(AppData()..user.value = User(id: 'u1', userName: 'me'));
      final m = _MockSocialService();
      final c = PostDetailController(service: m);
      c.post(p('p1'));

      when(() => m.likePost(any()))
          .thenAnswer((_) async => ApiResponse.success(true));
      when(() => m.getPostLikes(any())).thenAnswer((_) async =>
          ApiResponse.success([PostLike(userId: 'u1', nickname: '我')]));

      await c.toggleLike();

      verify(() => m.getPostLikes(any())).called(1);
      expect(
        c.likers.map((l) => l.userId).toList(),
        ['u1'],
        reason: 'PP-016：点赞后点赞墙立即出现自己，无需退出重进',
      );
    });
  });

  group('PP-017 详情页删除入口（仅作者可见）', () {
    testWidgets('作者看自己的动态 → AppBar 有删除入口', (tester) async {
      Get.put<AppData>(AppData()..user.value = User(id: 'u1', userName: 'me'));
      Get.put<PostDetailController>(
          _StubDetail(service: _MockSocialService()));
      Get.find<PostDetailController>().post(p('p1', userId: 'u1'));
      await tester.pumpWidget(const GetMaterialApp(home: PostDetailView()));
      await tester.pump();

      expect(
        find.byIcon(Icons.delete_outline),
        findsOneWidget,
        reason: 'PP-017：详情页对作者必须提供删除入口（deletePost 原是死代码）',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('非作者看他人动态 → 无删除入口', (tester) async {
      Get.put<AppData>(
          AppData()..user.value = User(id: 'other', userName: 'other'));
      Get.put<PostDetailController>(
          _StubDetail(service: _MockSocialService()));
      Get.find<PostDetailController>().post(p('p1', userId: 'u1'));
      await tester.pumpWidget(const GetMaterialApp(home: PostDetailView()));
      await tester.pump();

      expect(
        find.byIcon(Icons.delete_outline),
        findsNothing,
        reason: 'PP-017：非作者不得看到删除入口',
      );
      expect(tester.takeException(), isNull);
    });
  });
}
