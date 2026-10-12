import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_view.dart';
import 'package:xzll_im_flutter_client/screens/post/utils/moments_cover.dart';

/// 朋友圈封面（微信级封面交互）：
/// - coverSource 纯函数：空/空白 → null；相对 URL 拼全；完整 URL 原样
/// - MomentsCoverStore：SharedPreferences 存取闭环
/// - banner widget：无自定义封面（默认渐变）/ 有自定义封面（Image.network +
///   加载失败回退默认渐变）两态渲染无红屏
void main() {
  setUp(Get.reset);
  tearDown(Get.reset);

  group('coverSource 纯函数', () {
    test('null / 空串 / 纯空白 → null（走默认渐变）', () {
      expect(coverSource(null), isNull);
      expect(coverSource(''), isNull);
      expect(coverSource('   '), isNull);
    });

    test('相对路径 → 拼白名单完整 URL', () {
      final url = coverSource('s/abc123');
      expect(url, isNotNull);
      expect(url!.contains('/api/file/s/'), isTrue);
    });

    test('完整 http URL → 原样返回（getFullAvatarUrl 防御语义）', () {
      const full = 'https://cdn.example.com/cover.jpg';
      expect(coverSource(full), full);
    });
  });

  group('MomentsCoverStore（走查 7 轮：服务端持久化）', () {
    // 注入服务端 IO（默认实现走 http，测试环境不可用）
    MomentsCoverStore putStore({
      Map<String, dynamic>? serverProfile,
      bool updateOk = true,
    }) =>
        Get.put(MomentsCoverStore(
          fetchProfileImpl: () async => serverProfile,
          updateProfileImpl: (_) async => updateOk,
        ));

    test('默认无封面；setCover 本地+服务端；新实例 load 回读；clear 复位', () async {
      SharedPreferences.setMockInitialValues({});
      final store = putStore();
      await store.load();
      expect(store.cover.value, '');

      expect(await store.setCover('s/cover1'), isTrue);
      expect(store.cover.value, 's/cover1');

      // 新实例回读缓存（服务端未知态 null → 保留缓存）
      Get.reset();
      final store2 = putStore();
      await store2.load();
      expect(store2.cover.value, 's/cover1');

      await store2.clear();
      expect(store2.cover.value, '');
      Get.reset();
      final store3 = putStore();
      await store3.load();
      expect(store3.cover.value, '');
    });

    test('服务端持久化生效：load 时服务端封面覆盖本地缓存（重装恢复）', () async {
      SharedPreferences.setMockInitialValues({});
      final store = putStore(serverProfile: {'momentsCoverUrl': 's/from-server'});
      await store.load();
      expect(store.cover.value, 's/from-server');
    });

    test('服务端明确为空 → 清本地缓存（多端一致）', () async {
      SharedPreferences.setMockInitialValues({kMomentsCoverUrlKey: 's/stale'});
      final store = putStore(serverProfile: {'momentsCoverUrl': ''});
      await store.load();
      expect(store.cover.value, '');
    });

    test('setCover 服务端失败 → 回滚旧值', () async {
      SharedPreferences.setMockInitialValues({kMomentsCoverUrlKey: 's/old'});
      final store = putStore(updateOk: false);
      await store.load();
      expect(store.cover.value, 's/old');

      expect(await store.setCover('s/new'), isFalse);
      expect(store.cover.value, 's/old');
    });

    test('coverFromProfile 纯函数：null/空串/空白规整为空串', () {
      expect(MomentsCoverStore.coverFromProfile(null), '');
      expect(MomentsCoverStore.coverFromProfile({}), '');
      expect(MomentsCoverStore.coverFromProfile({'momentsCoverUrl': '  '}), '');
      expect(MomentsCoverStore.coverFromProfile({'momentsCoverUrl': ' s/x '}), 's/x');
    });

    test('构造时已带历史值（mock 预置）→ load 读出', () async {
      SharedPreferences.setMockInitialValues(
          {kMomentsCoverUrlKey: 's/legacy'});
      final store = putStore();
      await store.load();
      expect(store.cover.value, 's/legacy');
    });
  });

  group('banner widget 两态渲染', () {
    Future<void> pumpWithPost(WidgetTester tester) async {
      final c = PostListController();
      Get.put(c);
      await tester.pumpWidget(
        GetMaterialApp(
          getPages: [
            GetPage(
              name: RouterName.postCreate,
              page: () => const Scaffold(body: Text('post-create')),
            ),
            GetPage(
              name: RouterName.postDetail,
              page: () => const Scaffold(body: Text('post-detail')),
            ),
          ],
          home: const PostListView(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      c.loadFailed.value = false;
      c.isLoading.value = false;
      c.posts.add(Post(
        id: '1',
        userId: 'u1',
        content: '正文',
        nickname: '林小风',
        createdAt: '2 小时前',
      ));
      await tester.pump();
    }

    testWidgets('无自定义封面 → 默认渐变 banner + 左下更换封面相机，无红屏',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpWithPost(tester);

      // 默认态：无封面图 widget，有左下封面相机入口（Icons.photo_camera 实心，
      // 区别于 AppBar 发布按钮的 photo_camera_outlined）
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.photo_camera), findsOneWidget);
      expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('有自定义封面 → Image.network 展示（失败回退默认渐变），无红屏',
        (tester) async {
      SharedPreferences.setMockInitialValues(
          {kMomentsCoverUrlKey: 's/my-cover'});
      await pumpWithPost(tester);

      // 测试环境 HTTP mock 400 → errorBuilder 回退默认渐变容器，不抛异常
      expect(find.byIcon(Icons.photo_camera), findsOneWidget);
      expect(tester.takeException(), isNull);
      // 网络图加载失败异步完成后仍无红屏
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  });
}
