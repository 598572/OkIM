import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_view.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/join_request_banner_policy.dart';

/// 群聊页顶部「加入申请」横条：显示策略纯函数 + 横条 widget 渲染/关闭交互。
void main() {
  group('JoinRequestBannerPolicy.shouldShow', () {
    test('群主 + 有待审 → 显示', () {
      expect(
        JoinRequestBannerPolicy.shouldShow(
            pendingCount: 2, isOwner: true, isAdmin: false, dismissed: false),
        isTrue,
      );
    });

    test('管理员 + 有待审 → 显示', () {
      expect(
        JoinRequestBannerPolicy.shouldShow(
            pendingCount: 1, isOwner: false, isAdmin: true, dismissed: false),
        isTrue,
      );
    });

    test('普通成员 / 无待审 / 已关闭 → 不显示', () {
      expect(
        JoinRequestBannerPolicy.shouldShow(
            pendingCount: 2, isOwner: false, isAdmin: false, dismissed: false),
        isFalse,
      );
      expect(
        JoinRequestBannerPolicy.shouldShow(
            pendingCount: 0, isOwner: true, isAdmin: false, dismissed: false),
        isFalse,
      );
      expect(
        JoinRequestBannerPolicy.shouldShow(
            pendingCount: 2, isOwner: true, isAdmin: false, dismissed: true),
        isFalse,
      );
    });
  });

  group('ChatJoinRequestBanner widget', () {
    testWidgets('渲染文案与关闭按钮，无红屏；点关闭回调触发', (tester) async {
      var closed = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ChatJoinRequestBanner(
            count: 2,
            onOpen: () {},
            onClose: () => closed = true,
          ),
        ),
      ));

      expect(tester.takeException(), isNull);
      expect(find.text('2 位用户申请加入群聊'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(closed, isTrue);
    });

    testWidgets('点击横条主体触发 onOpen（进审批页）', (tester) async {
      var opened = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ChatJoinRequestBanner(
            count: 5,
            onOpen: () => opened = true,
            onClose: () {},
          ),
        ),
      ));

      await tester.tap(find.text('5 位用户申请加入群聊'));
      await tester.pump();
      expect(opened, isTrue);
    });
  });
}
