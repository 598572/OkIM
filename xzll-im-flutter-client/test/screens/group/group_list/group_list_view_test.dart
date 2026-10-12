import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/group/group_list/group_list_binding.dart';
import 'package:xzll_im_flutter_client/screens/group/group_list/group_list_logic.dart';
import 'package:xzll_im_flutter_client/screens/group/group_list/group_list_view.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 群列表页 widget test（分片 4）。
///
/// 钉住：置顶群浅灰底+置顶图标、搜索按群名过滤、失败态+重试回到空态、无红屏。
/// 测试环境 flutter_test 的 mock HttpClient 对一切请求返回 400，
/// loadGroups 会确定性走完并落到空列表（loadFailed=false）。
void main() {
  tearDown(Get.reset);

  Future<GroupListLogic> pumpGroupList(WidgetTester tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: '/',
            page: () => const Scaffold(body: SizedBox()),
          ),
          GetPage(
            name: RouterName.groupList,
            page: () => const GroupListView(),
            binding: GroupListBinding(),
          ),
        ],
        initialRoute: '/',
      ),
    );
    Get.toNamed(RouterName.groupList);
    await tester.pump();
    // 等 onInit 的 loadGroups 走完 mock 400 网络返回
    await tester.pump(const Duration(milliseconds: 300));
    return Get.find<GroupListLogic>();
  }

  Map<String, dynamic> group(String id, String name, {bool pinned = false}) => {
    'groupId': id,
    'groupName': name,
    'groupAvatar': '',
    'currentCount': 3,
    'isPinned': pinned,
  };

  testWidgets('置顶群浅灰底+置顶图标，非置顶群无图标', (tester) async {
    final logic = await pumpGroupList(tester);
    logic.groups.assignAll([
      group('9001', '摸鱼群'),
      group('9002', '技术交流群', pinned: true),
    ]);
    await tester.pump();

    final pinnedTile = find.widgetWithText(ListTile, '技术交流群');
    expect(pinnedTile, findsOneWidget);
    expect(tester.widget<ListTile>(pinnedTile).tileColor, OkColors.bgPress);
    expect(
      find.descendant(of: pinnedTile, matching: find.byIcon(Icons.push_pin)),
      findsOneWidget,
    );

    final normalTile = find.widgetWithText(ListTile, '摸鱼群');
    expect(
      find.descendant(of: normalTile, matching: find.byIcon(Icons.push_pin)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索按群名过滤，清空恢复全部', (tester) async {
    final logic = await pumpGroupList(tester);
    logic.groups.assignAll([group('9001', '技术交流群'), group('9002', '摸鱼群')]);
    await tester.pump();

    await tester.enterText(find.byType(TextField), '技术');
    await tester.pump();
    expect(find.text('技术交流群'), findsOneWidget);
    expect(find.text('摸鱼群'), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(find.text('技术交流群'), findsOneWidget);
    expect(find.text('摸鱼群'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索无结果展示无结果空态', (tester) async {
    final logic = await pumpGroupList(tester);
    logic.groups.assignAll([group('9001', '技术交流群')]);
    await tester.pump();

    await tester.enterText(find.byType(TextField), '不存在');
    await tester.pump();
    expect(find.text('未找到相关群聊'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('失败态展示加载失败+重试，点重试回到空态无红屏', (tester) async {
    final logic = await pumpGroupList(tester);
    logic.loadFailed.value = true;
    await tester.pump();

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // mock 网络 400 → 空列表 → 空态（重试动作本身不抛异常）
    expect(find.text('暂无群聊'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有待审申请时顶部显示「N 条入群申请」入口，为 0 时不显示', (tester) async {
    final logic = await pumpGroupList(tester);
    logic.groups.assignAll([group('9001', '技术交流群')]);
    await tester.pump();

    // 默认 0（mock 网络拉取失败静默）：不显示入口
    expect(find.textContaining('入群申请'), findsNothing);

    logic.joinPendingCount.value = 3;
    await tester.pump();
    expect(find.text('3 条入群申请'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
