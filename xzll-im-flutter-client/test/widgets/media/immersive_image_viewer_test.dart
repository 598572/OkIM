import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/media/immersive_image_viewer.dart';

/// CH7W-050 收尾批：微信式沉浸全屏图查看器。
/// 此前 _FullScreenImagePage 是白底带 AppBar 的普通页面，「不像全屏放大」；
/// 沉浸式要求：黑背景、无 AppBar、可缩放（InteractiveViewer）、可一键关闭。
void main() {
  Future<void> pushViewer(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (ctx) {
        return Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.push(
                ctx,
                MaterialPageRoute(
                  builder: (_) => ImmersiveImageViewer(url: 'http://x/a.jpg'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        );
      }),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('黑底沉浸式：无 AppBar、含 InteractiveViewer 与关闭按钮', (tester) async {
    await pushViewer(tester);

    expect(find.byType(ImmersiveImageViewer), findsOneWidget);
    expect(find.byType(AppBar), findsNothing, reason: '沉浸式不得有导航栏');
    expect(find.byType(InteractiveViewer), findsOneWidget, reason: '支持捏合/双击缩放');
    expect(find.byIcon(Icons.close), findsOneWidget);
    // 黑底是「全屏放大观感」的核心：页面 Scaffold 必须纯黑
    expect(
      find.byWidgetPredicate((w) => w is Scaffold && w.backgroundColor == Colors.black),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击关闭按钮返回原页', (tester) async {
    await pushViewer(tester);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(find.byType(ImmersiveImageViewer), findsNothing);
  });

  testWidgets('双击屏幕放大到最大档，再双击还原（CH7W-050：没有放大到最大）', (tester) async {
    await pushViewer(tester);

    final viewerFinder =
        find.byWidgetPredicate((w) => w is ImmersiveImageViewer);
    InteractiveViewer interactiveOf(ImmersiveImageViewer v) =>
        tester.widget<InteractiveViewer>(find.descendant(
          of: viewerFinder,
          matching: find.byType(InteractiveViewer),
        ));

    // 直接触发双击回调（flutter_test 无 doubleTap 助手；框架的手势识别归官方测，
    // 这里钉的是「双击 → 放大到最大档 / 还原」的组件逻辑）
    Future<void> fireDoubleTap() async {
      final detector = tester.widget<GestureDetector>(find.byWidgetPredicate(
        (w) => w is GestureDetector && w.onDoubleTap != null,
      ));
      detector.onDoubleTapDown!(
        TapDownDetails(localPosition: const Offset(200, 300)),
      );
      detector.onDoubleTap!();
      await tester.pumpAndSettle();
    }

    await fireDoubleTap();
    final scaleAfterZoom =
        interactiveOf(tester.widget<ImmersiveImageViewer>(viewerFinder))
            .transformationController!
            .value
            .getMaxScaleOnAxis();
    expect(scaleAfterZoom, greaterThan(1.5),
        reason: '双击必须显著放大（≥1.5x），否则还是「没放大到最大」');

    // 再双击 → 还原
    await fireDoubleTap();
    final scaleAfterReset =
        interactiveOf(tester.widget<ImmersiveImageViewer>(viewerFinder))
            .transformationController!
            .value
            .getMaxScaleOnAxis();
    expect(scaleAfterReset, closeTo(1.0, 0.01));
  });

  testWidgets('CH7W-061：1:1 态单击屏幕关闭查看器', (tester) async {
    await pushViewer(tester);

    final detector = tester.widget<GestureDetector>(find.byWidgetPredicate(
      (w) => w is GestureDetector && w.onDoubleTap != null,
    ));
    expect(detector.onTap, isNotNull, reason: '必须响应单击');

    detector.onTap!();
    await tester.pumpAndSettle();

    expect(find.byType(ImmersiveImageViewer), findsNothing,
        reason: '微信语义：1:1 态单击=退出查看器');
  });

  testWidgets('CH7W-061：放大态单击先还原到 1:1 而不是直接退出', (tester) async {
    await pushViewer(tester);

    Future<void> fireDoubleTapZoomIn() async {
      final dt = tester.widget<GestureDetector>(find.byWidgetPredicate(
        (w) => w is GestureDetector && w.onDoubleTap != null,
      ));
      dt.onDoubleTapDown!(
        TapDownDetails(localPosition: const Offset(200, 300)),
      );
      dt.onDoubleTap!();
      await tester.pump();
    }

    await fireDoubleTapZoomIn();

    final t = tester.widget<GestureDetector>(find.byWidgetPredicate(
      (w) => w is GestureDetector && w.onDoubleTap != null,
    ));
    // 以实际 scale 为真值源：放大态单击应还原而非退出
    t.onTap!();
    await tester.pumpAndSettle();

    expect(find.byType(ImmersiveImageViewer), findsOneWidget,
        reason: '放大态单击=恢复 1:1，不得直接关闭');
    final restored =
        tester.widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getMaxScaleOnAxis();
    expect(restored, closeTo(1.0, 0.01));

    // 收尾销毁树，不留挂起的路由/动画给后续用例
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
