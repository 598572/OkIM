import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_view.dart';

/// 朋友圈列表（片 3 照稿 s-moments）：
/// 渐变 banner、动态卡（昵称/正文/时间/点赞评论计数）、失败态+重试、
/// 完整空态、「我的动态」过滤模式、发布入口。
void main() {
  late PostListController c;

  setUp(Get.reset);
  tearDown(Get.reset);

  Future<void> pumpPostList(WidgetTester tester) async {
    c = PostListController();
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
    // onInit 的 loadPosts 异步完成：测试环境 HTTP 被 flutter_test mock 为 400
    // → 首屏进入失败态。pump(duration) 推进 fake clock 让 Dio 完成
    // （骨架屏 shimmer 为周期动画，禁 pumpAndSettle）
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('首屏加载失败 → 失败态（网络连接失败 + 重新加载），无红屏', (tester) async {
    await pumpPostList(tester);

    expect(find.text('网络连接失败'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无帖子且加载成功 → 完整空态（标题+副文案+发动态按钮），无红屏', (tester) async {
    await pumpPostList(tester);

    c.loadFailed.value = false;
    c.isLoading.value = false;
    await tester.pump();

    expect(find.text('还没有动态'), findsOneWidget);
    expect(find.text('发布第一条动态，和朋友分享此刻吧'), findsOneWidget);
    expect(find.text('发动态'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有帖子 → 动态卡（昵称/正文/时间/点赞评论数）+ 右上角发布按钮', (tester) async {
    await pumpPostList(tester);

    c.loadFailed.value = false;
    c.posts.add(
      Post(
        id: '1',
        userId: 'u1',
        content: '今天天气不错',
        nickname: '林小风',
        createdAt: '2 小时前',
        likeCount: 3,
        commentCount: 1,
      ),
    );
    await tester.pump();

    expect(find.text('林小风'), findsOneWidget);
    expect(find.text('今天天气不错'), findsOneWidget);
    expect(find.text('2 小时前'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    // 右上角半透明发布按钮存在（照稿 .mom-pub）
    expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点右上角发布按钮 → 弹出输入 sheet（发表朋友圈/这一刻的想法…）', (tester) async {
    await pumpPostList(tester);

    await tester.tap(find.byIcon(Icons.photo_camera_outlined));
    await tester.pump();

    expect(find.text('发表朋友圈'), findsOneWidget);
    expect(find.text('这一刻的想法…'), findsOneWidget);
    expect(find.text('发布'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('「我的动态」模式：AppBar 标题切换 + 空态文案切换', (tester) async {
    await pumpPostList(tester);

    c.onlyMine.value = true;
    c.loadFailed.value = false;
    c.isLoading.value = false;
    await tester.pump();

    expect(find.text('我的动态'), findsOneWidget); // AppBar 标题
    expect(find.text('还没有发布过动态'), findsOneWidget);
    expect(find.text('点右上角相机，记录第一条动态'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('「我的动态」过滤：有登录态 id 时仅展示本人动态（controller 层）', (tester) async {
    await pumpPostList(tester);

    // 无 AppData（未登录）→ currentUserId 为空 → 不过滤（照稿兜底语义）
    c.posts.addAll([
      Post(id: '1', userId: 'me', content: 'a', nickname: '我'),
      Post(id: '2', userId: 'other', content: 'b', nickname: '别人'),
    ]);
    c.loadFailed.value = false;
    c.onlyMine.value = true;
    expect(c.displayPosts.length, 2);

    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('仅自己可见动态标注「仅自己可见」，普通动态不标', (tester) async {
    await pumpPostList(tester);

    c.loadFailed.value = false;
    c.posts.addAll([
      Post(id: '1', userId: 'u1', content: '私密动态', nickname: '我', visibility: 2),
      Post(id: '2', userId: 'u2', content: '普通动态', nickname: '别人'),
    ]);
    await tester.pump();

    expect(find.text('仅自己可见'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
