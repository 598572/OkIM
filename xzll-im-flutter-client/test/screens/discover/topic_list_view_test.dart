import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_detail/topic_detail_binding.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_detail/topic_detail_view.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_list/topic_list_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_list/topic_list_view.dart';

/// 可控桩：返回固定话题列表（真接口 topic/list 的解析路径）
Future<ApiResponse<Map<String, dynamic>>> _fakeFetch() async {
  return ApiResponse.success({
    'records': [
      {
        'id': 1,
        'name': '摄影',
        'description': '用镜头记录生活',
        'postCount': 58,
        'status': 1,
        'createdAt': '2026-08-01 10:00:00',
      },
      {
        'id': 2,
        'name': '设计',
        'description': '设计圈的日常',
        'postCount': 24,
      },
    ],
    'total': 2,
  });
}

/// 话题广场 widget 测试（微信级：真接口 topic/list → 话题卡 → 话题详情）
void main() {
  late TopicListController c;

  setUp(Get.reset);
  tearDown(Get.reset);

  Future<void> pumpTopicList(WidgetTester tester, {TopicListFetcher? fetcher}) async {
    c = TopicListController(fetcher: fetcher ?? _fakeFetch);
    Get.put(c);
    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: RouterName.topicDetail,
            page: () => const TopicDetailView(),
            binding: TopicDetailBinding(),
          ),
        ],
        home: const TopicListView(),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('渲染真接口话题卡（名称/描述/内容数），无红屏', (tester) async {
    await pumpTopicList(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('摄影'), findsOneWidget);
    expect(find.text('用镜头记录生活'), findsOneWidget);
    expect(find.text('58 篇内容'), findsOneWidget);
    expect(find.text('设计'), findsOneWidget);
    expect(find.text('设计圈的日常'), findsOneWidget);
    expect(find.text('24 篇内容'), findsOneWidget);
  });

  testWidgets('点击话题卡 → 进话题详情页，无红屏', (tester) async {
    await pumpTopicList(tester);

    await tester.tap(find.text('摄影'));
    await tester.pump();
    // 等 loadDetail 的 HTTP mock 完成（详情页内容由 topic_detail_view_test 单独覆盖）
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
    expect(Get.currentRoute, RouterName.topicDetail);
    expect(find.text('#话题#'), findsOneWidget); // topic 未返回时的标题兜底
  });

  testWidgets('接口失败：失败态 + 重试，无红屏', (tester) async {
    var ok = false;
    await pumpTopicList(tester, fetcher: () async {
      if (ok) return _fakeFetch();
      return ApiResponse.error('获取话题列表失败');
    });

    expect(tester.takeException(), isNull);
    expect(find.text('话题加载失败'), findsOneWidget);

    ok = true;
    await tester.tap(find.text('重新加载'));
    await tester.pump();
    await tester.pump();
    expect(find.text('摄影'), findsOneWidget);
  });
}
