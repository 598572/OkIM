import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';

void main() {
  const normalChild = Key('normal');

  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('loading 态渲染骨架屏行且无红屏', (tester) async {
    await tester.pumpWidget(wrap(const OkPageStates(
      state: OkPageState.loading,
      skeletonRows: 3,
      child: SizedBox(key: normalChild),
    )));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(OkSkeletonList), findsOneWidget);
    expect(find.byKey(normalChild), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('empty 态渲染标题/副文/CTA，点 CTA 生效', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(wrap(OkPageStates(
      state: OkPageState.empty,
      empty: OkEmptyData(
        title: '暂无会话',
        subtitle: '和朋友打个招呼，开始聊天吧',
        ctaLabel: '发起聊天',
        onCta: () => tapped++,
      ),
      child: const SizedBox(key: normalChild),
    )));
    expect(tester.takeException(), isNull);
    expect(find.text('暂无会话'), findsOneWidget);
    expect(find.text('和朋友打个招呼，开始聊天吧'), findsOneWidget);
    expect(find.byKey(normalChild), findsNothing);
    await tester.tap(find.text('发起聊天'));
    await tester.pump();
    expect(tapped, 1);
  });

  testWidgets('failed 态渲染错误提示 + 重试按钮回调', (tester) async {
    var retried = 0;
    await tester.pumpWidget(wrap(OkPageStates(
      state: OkPageState.failed,
      failedTitle: '消息加载失败',
      failedSubtitle: '网络开小差了，请稍后重试',
      onRetry: () => retried++,
      child: const SizedBox(key: normalChild),
    )));
    expect(tester.takeException(), isNull);
    expect(find.text('消息加载失败'), findsOneWidget);
    expect(find.text('网络开小差了，请稍后重试'), findsOneWidget);
    await tester.tap(find.text('重新加载'));
    await tester.pump();
    expect(retried, 1);
  });

  testWidgets('normal 态透传 child', (tester) async {
    await tester.pumpWidget(wrap(const OkPageStates(
      state: OkPageState.normal,
      child: SizedBox(key: normalChild),
    )));
    expect(tester.takeException(), isNull);
    expect(find.byKey(normalChild), findsOneWidget);
    expect(find.byType(OkSkeletonList), findsNothing);
  });

  testWidgets('四态切换 loading→normal 无红屏', (tester) async {
    late StateSetter setOuter;
    var state = OkPageState.loading;
    await tester.pumpWidget(wrap(StatefulBuilder(
      builder: (context, setState) {
        setOuter = setState;
        return OkPageStates(
          state: state,
          child: const SizedBox(key: normalChild),
        );
      },
    )));
    setOuter(() => state = OkPageState.normal);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(normalChild), findsOneWidget);
  });
}
