import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_binding.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_view.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_view.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// F1（B-R5-8 走查发现）：我的动态/朋友圈列表点动态卡片无响应，进不了详情页。
/// 本用例在 widget 层复现：点卡片正文后当前路由应为 postDetail。
class _MockSocialService extends Mock implements SocialService {}

void main() {
  late _MockSocialService service;

  setUp(() {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({});
    service = _MockSocialService();
    when(() => service.getPostList(
          circleId: any(named: 'circleId'),
          page: any(named: 'page'),
        )).thenAnswer((_) async => ApiResponse.success({
          'records': [
            {'id': 'p1', 'userId': 'u1', 'content': '动态一', 'nickname': '张三'},
          ],
        }));
  });

  tearDown(Get.reset);

  testWidgets('点动态卡片 → 跳转详情页', (tester) async {
    Get.put(AppData());
    Get.put(PostListController(service: service));
    await tester.pumpWidget(GetMaterialApp(
      getPages: [
        GetPage(name: '/', page: () => const SizedBox.shrink()),
        GetPage(
          name: RouterName.postDetail,
          page: () => const PostDetailView(),
          binding: PostDetailBinding(),
        ),
      ],
      home: const PostListView(),
    ));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('动态一'), findsOneWidget, reason: '列表应渲染出帖子');

    await tester.tap(find.text('动态一'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(
      Get.currentRoute,
      RouterName.postDetail,
      reason: 'F1：点卡片必须进入详情页（真机 v13 实测无响应）',
    );
  });
}
