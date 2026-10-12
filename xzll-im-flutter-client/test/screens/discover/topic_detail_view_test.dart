import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_detail/topic_detail_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_detail/topic_detail_view.dart';

/// 话题详情（片 3 照稿：s-postdetail 同构帖子流，空态保留）。
void main() {
  late TopicDetailController c;

  setUp(Get.reset);
  tearDown(Get.reset);

  Future<void> pumpTopicDetail(WidgetTester tester) async {
    c = TopicDetailController();
    Get.put(c);
    await tester.pumpWidget(GetMaterialApp(home: const TopicDetailView()));
    // onInit 的 loadDetail 异步完成：测试环境 HTTP mock 400 → 空列表
    // 只用 pump：OkPageStates 骨架屏 shimmer 为周期动画；
    // pump(duration) 推进 fake clock 让 Dio mock 400 完成
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('该话题无帖子 → 完整空态（该话题还没有帖子/来发第一条吧），无红屏', (tester) async {
    await pumpTopicDetail(tester);

    expect(find.text('该话题还没有帖子'), findsOneWidget);
    expect(find.text('来发第一条吧'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有帖子 → tp-post 同构卡片（作者/正文/计数），无红屏', (tester) async {
    await pumpTopicDetail(tester);

    c.isLoading.value = false;
    c.posts.add(
      Post(
        id: '1',
        userId: 'u1',
        nickname: '林小风',
        content: '话题广场第一条帖子',
        likeCount: 5,
        commentCount: 2,
      ),
    );
    await tester.pump();

    expect(find.text('林小风'), findsOneWidget);
    expect(find.text('话题广场第一条帖子'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
