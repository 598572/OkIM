import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_view.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// 朋友圈交互修复批（ch7w-026/027/045）：
/// - CH7W-026 点赞失败不再静默 → toast「操作失败，请重试」
/// - CH7W-027 第 2 页加载失败不再静默 → toast「加载失败，请重试」+ hasMore 保持可重试
/// - CH7W-045 长按删除伪撤销 → 真撤销（乐观删除 + 失败回滚 + 请求/撤销竞态）
class _MockSocialService extends Mock implements SocialService {}

void main() {
  late _MockSocialService mock;

  setUp(() => Get.testMode = true);
  tearDown(() => Get.reset());

  Post mine1() => Post(
      id: 'mine1', userId: 'me', content: '第一条动态', nickname: '我');
  Post mine2() =>
      Post(id: 'mine2', userId: 'me', content: '第二条动态', nickname: '我');

  /// 渲染列表页（mock 必须先创建并 stub 好 getPostList，onInit 会拉第 1 页）
  Future<PostListController> pumpList(
      WidgetTester tester, _MockSocialService m) async {
    final c = PostListController(service: m);
    Get.put(c);
    await tester.pumpWidget(const GetMaterialApp(home: PostListView()));
    await tester.pump();
    await tester.pump();
    return c;
  }

  void stubPage1({List<Post> records = const []}) {
    when(() => mock.getPostList(
        circleId: any(named: 'circleId'), page: any(named: 'page'))).thenAnswer(
        (_) async => ApiResponse.success({
              'records': records.map((p) => p.toJson()).toList(),
              'total': records.length,
            }));
  }

  /// 长按第一条动态 → 确认弹窗 → 点「删除」
  Future<void> confirmDeleteFirst(WidgetTester tester) async {
    await tester.longPress(find.text('第一条动态'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300)); // 弹窗入场
    await tester.tap(find.text('删除'));
    await tester.pump();
  }

  group('CH7W-026 点赞失败不静默', () {
    testWidgets('点赞接口失败 → toast「操作失败，请重试」，无红屏', (tester) async {
      mock = _MockSocialService();
      stubPage1(records: [mine1()]);
      when(() => mock.likePost('mine1'))
          .thenAnswer((_) async => ApiResponse.error('点赞失败'));
      final c = await pumpList(tester, mock);

      await tester.tap(find.byIcon(Icons.favorite_border));
      await tester.pump();
      await tester.pump();

      expect(find.text('操作失败，请重试'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // 失败不改本地点赞态
      expect(c.posts[0].isLiked, isFalse);
    });
  });

  group('CH7W-027 第 2 页加载失败不静默', () {
    testWidgets('非首屏失败 → toast「加载失败，请重试」，再次触发可重试成功', (tester) async {
      mock = _MockSocialService();
      var listCalls = 0;
      when(() => mock.getPostList(
          circleId: any(named: 'circleId'), page: any(named: 'page')))
          .thenAnswer((_) async {
        listCalls++;
        if (listCalls == 1) {
          return ApiResponse.success({
            'records': [mine1().toJson()],
            'total': 5,
          });
        }
        if (listCalls == 2) {
          return ApiResponse.error('获取帖子列表失败');
        }
        return ApiResponse.success({
          'records': [mine2().toJson()],
          'total': 5,
        });
      });
      final c = await pumpList(tester, mock);
      expect(c.posts.length, 1);

      // 第 2 页失败：toast + hasMore 保持 true
      await c.loadPosts();
      await tester.pump();
      await tester.pump();

      expect(find.text('加载失败，请重试'), findsOneWidget);
      expect(c.hasMore.value, isTrue);
      expect(c.posts.length, 1);

      // 再次滚动触发可重试成功
      await c.loadPosts();
      await tester.pump();
      await tester.pump();

      expect(c.posts.length, 2);
      expect(c.posts.any((p) => p.id == 'mine2'), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('CH7W-045 长按删除真撤销（乐观删除 + 失败回滚）', () {
    testWidgets('删除成功：列表不回插 + 2 秒后 toast「已删除」，无红屏', (tester) async {
      mock = _MockSocialService();
      stubPage1(records: [mine1(), mine2()]);
      when(() => mock.deletePost('mine1'))
          .thenAnswer((_) async => ApiResponse.success(true));
      final c = await pumpList(tester, mock);
      c.onlyMine.value = true;
      await tester.pump();
      expect(c.posts.length, 2);

      await confirmDeleteFirst(tester);

      // 乐观移除 + 删除中 snackbar
      expect(c.posts.length, 1);
      expect(c.posts.any((p) => p.id == 'mine1'), isFalse);
      expect(find.text('删除中…'), findsOneWidget);

      // 请求完成 → 撤销窗口 2 秒 → toast 已删除，列表不回插
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();

      expect(find.text('已删除'), findsOneWidget);
      expect(c.posts.length, 1);
      expect(c.posts.any((p) => p.id == 'mine1'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('删除失败：自动回滚恢复 + toast「删除失败，请稍后重试」，无红屏', (tester) async {
      mock = _MockSocialService();
      stubPage1(records: [mine1(), mine2()]);
      when(() => mock.deletePost('mine1'))
          .thenAnswer((_) async => ApiResponse.error('删除失败'));
      final c = await pumpList(tester, mock);
      c.onlyMine.value = true;
      await tester.pump();

      await confirmDeleteFirst(tester);

      // 失败回滚：恢复原位，无「已删除」toast
      await tester.pump();
      await tester.pump();

      expect(find.text('删除失败，请稍后重试'), findsOneWidget);
      expect(c.posts.length, 2);
      expect(c.posts[0].id, 'mine1'); // 原位恢复
      expect(find.text('已删除'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('请求未返回时点撤销：本地恢复 + 请求结果被忽略，无红屏', (tester) async {
      mock = _MockSocialService();
      stubPage1(records: [mine1(), mine2()]);
      final gate = Completer<ApiResponse<bool>>();
      when(() => mock.deletePost('mine1')).thenAnswer((_) => gate.future);
      final c = await pumpList(tester, mock);
      c.onlyMine.value = true;
      await tester.pump();

      await confirmDeleteFirst(tester);
      expect(c.posts.length, 1); // 乐观移除
      expect(find.text('删除中…'), findsOneWidget);

      // 等 snackbar 入场动画完成再点撤销（否则 hit-test miss）
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('撤销'));
      await tester.pump();
      expect(c.posts.length, 2);
      expect(c.posts[0].id, 'mine1');
      expect(find.text('已删除，无法撤销'), findsNothing);

      // 请求随后成功 → 结果被忽略（不回插重复、不弹「已删除」）
      gate.complete(ApiResponse.success(true));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();

      expect(c.posts.length, 2);
      expect(c.posts.where((p) => p.id == 'mine1').length, 1);
      expect(find.text('已删除'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('请求已成功后点撤销：toast「已删除，无法撤销」，不回插，无红屏', (tester) async {
      mock = _MockSocialService();
      stubPage1(records: [mine1(), mine2()]);
      when(() => mock.deletePost('mine1'))
          .thenAnswer((_) async => ApiResponse.success(true));
      final c = await pumpList(tester, mock);
      c.onlyMine.value = true;
      await tester.pump();

      await confirmDeleteFirst(tester);
      await tester.pump(); // 请求完成，进入撤销窗口

      expect(find.text('删除中…'), findsOneWidget); // snackbar 仍在窗口内
      // 等 snackbar 入场动画完成再点撤销（否则 hit-test miss）
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('撤销'));
      await tester.pump();

      expect(find.text('已删除，无法撤销'), findsOneWidget);
      expect(c.posts.length, 1);
      expect(c.posts.any((p) => p.id == 'mine1'), isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  group('复核修复批 P2（撤销窗口死按钮 / 刷新重复帖 / 防重入静默）', () {
    testWidgets('2s 撤销窗口结束后 undoDelete：toast「已删除，无法撤销」非静默', (tester) async {
      mock = _MockSocialService();
      stubPage1(records: [mine1(), mine2()]);
      when(() => mock.deletePost('mine1'))
          .thenAnswer((_) async => ApiResponse.success(true));
      final c = await pumpList(tester, mock);
      c.onlyMine.value = true;
      await tester.pump();

      await confirmDeleteFirst(tester);
      await tester.pump(); // 请求完成 → 2s 撤销窗口开始

      // 窗口结束（「已删除」toast 顶掉 snackbar，撤销按钮不再可见）
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text('已删除'), findsOneWidget);

      // 窗口结束后的撤销（顶掉前一瞬点击/连点）不得静默 no-op
      c.undoDelete();
      await tester.pump();

      expect(find.text('已删除，无法撤销'), findsOneWidget,
          reason: '撤销窗口结束后 undoDelete 不得静默，必须 toast 无法撤销');
      expect(c.posts.length, 1); // 不回插
      expect(c.posts.any((p) => p.id == 'mine1'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('在途删除 + 刷新（服务端未删）+ 失败回滚：同 id 帖不重复', (tester) async {
      mock = _MockSocialService();
      stubPage1(records: [mine1(), mine2()]);
      final gate = Completer<ApiResponse<bool>>();
      when(() => mock.deletePost('mine1')).thenAnswer((_) => gate.future);
      final c = await pumpList(tester, mock);
      c.onlyMine.value = true;
      await tester.pump();

      await confirmDeleteFirst(tester);
      expect(c.posts.length, 1); // 乐观移除

      // 删除在途：刷新整表替换（服务端未删，帖子仍在）
      await c.refresh();
      await tester.pump();
      await tester.pump();
      expect(c.posts.length, 2);
      expect(c.posts.any((p) => p.id == 'mine1'), isTrue);

      // 请求失败 → 回滚：同 id 帖已存在必须跳过，不能重复插
      gate.complete(ApiResponse.error('删除失败'));
      await tester.pump();
      await tester.pump();

      expect(c.posts.where((p) => p.id == 'mine1').length, 1,
          reason: '刷新后失败回滚不得产生重复帖');
      expect(find.text('删除失败，请稍后重试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('删除在途时再删第二条：确认后 toast「正在处理上一条删除，请稍候」', (tester) async {
      mock = _MockSocialService();
      stubPage1(records: [mine1(), mine2()]);
      final gate = Completer<ApiResponse<bool>>();
      when(() => mock.deletePost('mine1')).thenAnswer((_) => gate.future);
      final c = await pumpList(tester, mock);
      c.onlyMine.value = true;
      await tester.pump();

      await confirmDeleteFirst(tester);
      expect(c.posts.length, 1);
      expect(find.text('删除中…'), findsOneWidget);

      // 删除在途：长按第二条 → 确认弹窗 → 点删除（防重入应被消费）
      // 注：OkSnackbar「删除中…」是 push 的 route，显示期间拦截列表手势——
      // 先等 snackbar 熄灭（3.5s）再长按，防重入窗口（请求在途）仍在
      await tester.pump(const Duration(seconds: 4));
      await tester.longPress(find.text('第二条动态'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // 弹窗入场
      await tester.tap(find.text('删除'));
      await tester.pump();

      expect(find.text('正在处理上一条删除，请稍候'), findsOneWidget);
      expect(c.posts.length, 1); // 第二条未被删除
      expect(tester.takeException(), isNull);

      // 收尾：走完第一条的撤销窗口
      gate.complete(ApiResponse.success(true));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
    });
  });
}
