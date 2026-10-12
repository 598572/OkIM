import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/widgets/media/fullscreen_media_viewer.dart';

/// CH7W-061：大图查看器微信基准三手势。
///
/// 根因：聊天图片真正的入口是 FullscreenMediaViewer（message_bubble → push，
/// 朋友圈九宫格同款），此前它是「半成品查看器」：
/// - 单击只是切换顶栏显隐，永远关不掉页面（微信语义：单击退出）
/// - 双击缩放完全没有（ImmersiveImageViewer 有但只有合并转发预览在用）
/// - PageView 翻页与 InteractiveViewer 缩放手势打架，放大后被横滑打断
/// 附带假成功陷阱：存图按钮点了弹「保存成功」，实际什么都没存（TODO 空壳）。
///
/// 本文件钉住五件事：单击关闭 / 双击放大还原 / 放大中禁翻页 /
/// 放大态单击先还原（作者原话「点击可以恢复」的核心护栏）/ 无假保存按钮。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final popped = <Route<dynamic>>[];
  final observer = _RecordingNavigatorObserver();

  setUp(() {
    HttpOverrides.global = _FakeHttpOverrides();
    Get.testMode = true;
    popped.clear();
    observer.onPopped = popped.add;
  });

  tearDown(() {
    HttpOverrides.global = null;
  });

  /// 用例收尾销毁整棵树（reviewer 惯例建议：挂起的动画/timer 随树释放，
  /// 不给后续用例留跨用例噪声）。各用例显式调用。
  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
  }

  Future<void> pumpViewer(WidgetTester tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        navigatorObservers: [observer],
        home: const FullscreenMediaViewer(mediaUrls: ['http://x/a.jpg']),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// 生产码里包住整个 body 的手势层，用 key 定位避免遍历序歧义。
  GestureDetector gestureLayer(WidgetTester tester) =>
      tester.widget<GestureDetector>(
        find.byKey(const ValueKey('ch7w061-gesture-layer')),
      );

  testWidgets('单击图片区域关闭查看器（微信语义）', (tester) async {
    await pumpViewer(tester);

    await tester.tap(find.byType(InteractiveViewer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(popped, hasLength(1),
        reason: '单击必须 pop 关闭查看器，而不是切顶栏显隐');

    await teardownTree(tester);
  });

  testWidgets('放大态单击先还原到 1:1 而不是直接退出（微信核心手感）', (tester) async {
    await pumpViewer(tester);

    final detector = gestureLayer(tester);
    detector.onDoubleTapDown!(
      TapDownDetails(localPosition: const Offset(150, 200)),
    );
    detector.onDoubleTap!();
    await tester.pump();

    // 放大态单击 → 还原，不退出
    detector.onTap!();
    await tester.pump();
    expect(popped, isEmpty, reason: '放大态单击必须还原缩放，不得关闭页面');

    final viewer =
        tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(),
        closeTo(1.0, 0.01), reason: '单击后应回到 1:1');

    // 再单击（此时已 1:1）→ 关闭
    detector.onTap!();
    await tester.pump(const Duration(milliseconds: 500));
    expect(popped, hasLength(1), reason: '1:1 态再单击才关闭查看器');

    await teardownTree(tester);
  });

  testWidgets('双击以点击点为锚放大到 3 档，再双击还原', (tester) async {
    await pumpViewer(tester);

    final detector = gestureLayer(tester);
    expect(detector.onDoubleTap, isNotNull, reason: '必须有双击缩放手势');

    detector.onDoubleTapDown!(
      TapDownDetails(localPosition: const Offset(150, 200)),
    );
    detector.onDoubleTap!();
    await tester.pump();

    final viewer =
        tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    final scaleAfterZoomIn =
        viewer.transformationController!.value.getMaxScaleOnAxis();
    expect(scaleAfterZoomIn, closeTo(3.0, 0.01), reason: '双击应放大到 3 档');

    detector.onDoubleTap!();
    await tester.pump();

    final scaleAfterRestore =
        viewer.transformationController!.value.getMaxScaleOnAxis();
    expect(scaleAfterRestore, closeTo(1.0, 0.01), reason: '再双击应还原');
  });

  testWidgets('放大状态下禁止左右翻页，还原后恢复（手势仲裁）', (tester) async {
    await pumpViewer(tester);

    PageView pageView() =>
        tester.widget<PageView>(find.byType(PageView));

    expect(pageView().physics, isNull,
        reason: '初始 1:1 状态允许左右滑动切换图片');

    final detector = gestureLayer(tester);
    detector.onDoubleTapDown!(
      TapDownDetails(localPosition: const Offset(150, 200)),
    );
    detector.onDoubleTap!();
    await tester.pump();

    expect(pageView().physics, isA<NeverScrollableScrollPhysics>(),
        reason: '放大后横滑必须是缩放平移手势，不得再触发翻页');

    detector.onDoubleTap!();
    await tester.pump();

    expect(pageView().physics, isNot(isA<NeverScrollableScrollPhysics>()),
        reason: '还原 1:1 后必须恢复翻页能力');

    await teardownTree(tester);
  });

  testWidgets('提供真实现的保存按钮（CH7W-064：gal 落相册，失败不假成功）', (tester) async {
    await pumpViewer(tester);

    // 契约翻转：假按钮曾在 CH7W-061 摘除；CH7W-064 接入 gal 真实现后
    // 按钮回归——点击走 SaveMediaService（测试环境平台通道不可用 →
    // 失败 toast），不得抛未捕获异常
    expect(find.byIcon(Icons.save_alt), findsOneWidget,
        reason: '存图真实现已接入，按钮应存在（gal + iOS AddUsage 权限已配）');
    await tester.tap(find.byIcon(Icons.save_alt));
    await tester.pump();
    // 走完 OkToast 2s 定时器，不留 pending timer
    await tester.pump(const Duration(milliseconds: 2200));
    expect(tester.takeException(), isNull);

    // 弱断言钉桩有效：fake 响应喂的是合法 PNG，解码不应落入 errorWidget
    expect(find.byIcon(Icons.broken_image), findsNothing,
        reason: '1x1 PNG 必须成功解码；出现 broken_image 说明 harness 桩失效');

    await teardownTree(tester);
  });
}

class _RecordingNavigatorObserver extends NavigatorObserver {
  void Function(Route<dynamic>)? onPopped;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    onPopped?.call(route);
  }
}

/// ===== 1x1 PNG 假响应：拦 HTTP 让网络图正常解码，避免异常噪声 =====
const String _kTinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

class _FakeHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

class _FakeHttpClient implements HttpClient {
  // NetworkImage 底层走 getUrl（不是 openUrl），必须两个都实现。
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeHttpClientRequest();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final List<int> _bytes = base64Decode(_kTinyPngBase64);

  @override
  int get statusCode => 200;

  // reviewer P2：以下成员显式实现，不再依赖 SDK 对 noSuchMethod 返回 null
  // 的宽容（cached_network_image / flutter_cache_manager 会读它们）。
  @override
  int get contentLength => _bytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  String get reasonPhrase => 'OK';

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  bool get isRedirect => false;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream.fromIterable([_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
