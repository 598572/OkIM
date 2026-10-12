import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 头像组件（设计系统 §1.1 头像彩底 + §1.4 头像约定）：
/// 无图时按昵称稳定取色（同一好友全局同色）、白字首字；
/// 有图加载失败时兜底首字彩底，不红屏。
void main() {
  test('avatarColorFor：同一昵称同色、结果落在 6 色板内、空昵称取首色', () {
    expect(avatarColorFor('阿哲'), avatarColorFor('阿哲'));
    expect(OkColors.avatarColors, contains(avatarColorFor('阿哲')));
    expect(OkColors.avatarColors, contains(avatarColorFor('林小风')));
    expect(OkColors.avatarColors, contains(avatarColorFor('Summer 夏')));
    expect(avatarColorFor(''), OkColors.avatarColors.first);
  });

  testWidgets('无图头像 → 首字彩底渲染，无红屏', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: OkAvatar(name: '阿哲'))),
    );

    expect(find.text('阿'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有图头像加载失败 → 兜底首字，无红屏', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OkAvatar(name: 'Summer 夏', imageUrl: 'http://127.0.0.1/x.png'),
        ),
      ),
    );
    await tester.pump();

    // CH7W-065 地基从 Image.network 迁移 CachedNetworkImage 后，包内部的
    // 失败链路（cacheManager→OctoImage→errorWidget）跨多层真实异步，
    // flutter_test 不可稳定等达。改为直接钉我们的接线契约：errorWidget
    // 被调用时必须渲染首字兜底（下载失败的真实表现即此路径）
    final cached = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(cached.errorWidget, isNotNull, reason: '必须配置失败兜底');
    final ctx = tester.element(find.byType(CachedNetworkImage));
    final fallback = cached.errorWidget!(ctx, 'http://127.0.0.1/x.png', Object());
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: fallback)));

    expect(find.text('S'), findsOneWidget, reason: '加载失败必须落到首字彩底');
    expect(tester.takeException(), isNull);
  });

  testWidgets('空名头像 → 中性人形图标兜底（不再渲染问号字符）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: OkAvatar(name: ''))),
    );

    expect(find.byIcon(Icons.person_outline), findsOneWidget);
    expect(find.text('?'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
