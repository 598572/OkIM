import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/group/group_notice/group_notice_binding.dart';
import 'package:xzll_im_flutter_client/screens/group/group_notice/group_notice_view.dart';

/// 群公告独立展示页 widget test（分片 4）。
///
/// 钉住：公告全文渲染、更新时间展示、编辑入口按角色条件显示（群主/管理员可见）、
/// 无公告空态、全程无红屏。
void main() {
  tearDown(Get.reset);

  Conversation groupConv() => Conversation(
    name: '技术交流群',
    headImage: '',
    lastMessage: '',
    timestamp: '',
    userId: '',
    unreadCount: 0,
    chatId: '100-2-9001',
    chatType: 2,
    groupId: '9001',
  );

  Future<void> pumpNoticePage(
    WidgetTester tester, {
    String notice = '周末团建，地点待定。',
    Object? updateTime,
    bool isOwner = false,
    bool isAdmin = false,
  }) async {
    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: '/',
            page: () => const Scaffold(body: SizedBox()),
          ),
          GetPage(
            name: RouterName.groupNotice,
            page: () => const GroupNoticeView(),
            binding: GroupNoticeBinding(),
          ),
        ],
        initialRoute: '/',
      ),
    );
    Get.toNamed(
      RouterName.groupNotice,
      arguments: <String, dynamic>{
        'groupId': '9001',
        'conversation': groupConv(),
        'notice': notice,
        'updateTime': updateTime,
        'isOwner': isOwner,
        'isAdmin': isAdmin,
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('渲染公告全文+更新时间，群主可见编辑入口，无红屏', (tester) async {
    final t = DateTime(2026, 3, 15, 9, 30);
    await pumpNoticePage(
      tester,
      updateTime: t.millisecondsSinceEpoch,
      isOwner: true,
    );

    expect(find.text('周末团建，地点待定。'), findsOneWidget);
    expect(find.textContaining('09:30'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('管理员同样可见编辑入口', (tester) async {
    await pumpNoticePage(tester, isAdmin: true);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('普通成员不可见编辑入口', (tester) async {
    await pumpNoticePage(tester);
    expect(find.text('周末团建，地点待定。'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无公告展示空态，群主编辑入口保留（可发起新公告）', (tester) async {
    await pumpNoticePage(tester, notice: '', isOwner: true);
    expect(find.text('暂无公告'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
