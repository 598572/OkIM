import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/emoji/emoji_picker_widget.dart';

/// CH7W-066：表情面板底部黄黑斑马纹（同类第 2 次复发）根治。
///
/// 真机实锤（K70 logcat）：`A RenderFlex overflowed by 270 pixels on the
/// bottom`——270 = 面板内容全高（网格 200 + tab 48 + 手势区 22）。
/// 根因：面板内容恒定需要全高，而外层 AnimatedContainer 收起态给 tight 高 0、
/// 展开动画每帧 tight 高都小于全高 → 收起态与动画中间帧全部溢出报错
/// （走查 8 轮修「SafeArea 挤压」后，CH7W-059 把 288 收到 248 去掉全部容差，
/// 该病复发）。修法契约：内容固定全高 + ClipRect 外置裁切 + 收起态不挂内容，
/// 任意帧零 RenderFlex overflow。
///
/// 本文件是 chat_view._buildEmojiPanel 的结构同构副本（私有方法无法直泵），
/// 改生产结构时必须同步此副本，否则守卫失效。
void main() {
  const kBottomInset = 22.0; // K70 手势导航条实测档位
  // 内容全高含两条 0.5 顶部分割线（外壳 + tab 栏，缺它 = 稳态恒差半像素 → 常驻斑马纹）
  const kPanelHeight = 249.0 + kBottomInset;

  // 与 chat_view._buildEmojiPanel 同构（CH7W-066 修复后形态）：
  // ClipRect 外置常开 + 收起态不挂子树 + OverflowBox 固定内容全高。
  // 结构漂移即守卫失效，改生产结构时必须同步此副本。
  Widget panelReplica({required bool open}) => ClipRect(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          height: open ? kPanelHeight : 0,
          child: open
              ? OverflowBox(
                  alignment: Alignment.bottomCenter,
                  minHeight: kPanelHeight,
                  maxHeight: kPanelHeight,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border:
                          Border(top: BorderSide(color: Colors.grey, width: 0.5)),
                    ),
                    child: EmojiPickerWidget(
                      onEmojiSelected: (_) {},
                      onBackspacePressed: () {},
                    ),
                  ),
                )
              : null,
        ),
      );

  Widget harness({required bool open}) => MaterialApp(
        home: Builder(builder: (ctx) {
          return Scaffold(
            body: MediaQuery(
              data: MediaQuery.of(ctx)
                  .copyWith(padding: const EdgeInsets.only(bottom: kBottomInset)),
              child: Column(
                children: [
                  const Spacer(),
                  panelReplica(open: open),
                ],
              ),
            ),
          );
        }),
      );

  /// 逐帧收集异常（takeException 一次只取一条，逐帧取干净再统一断言）
  Future<List<Object>> pumpFrames(
      WidgetTester tester, List<Duration> steps) async {
    final errors = <Object>[];
    for (final d in steps) {
      await tester.pump(d);
      final e = tester.takeException();
      if (e != null) errors.add(e);
    }
    return errors;
  }

  String describe(List<Object> errors) => errors
      .map((e) => e is FlutterError
          ? (e.message.split('\n').first)
          : e.toString())
      .join(' | ');

  testWidgets('收起态稳态（tight 高 0）：内容不得溢出报错', (tester) async {
    await tester.pumpWidget(harness(open: false));
    final errors = await pumpFrames(
        tester, [const Duration(milliseconds: 50), const Duration(milliseconds: 200)]);
    expect(errors, isEmpty, reason: '收起态每帧都在溢出（真机 270px 实锤）：${describe(errors)}');
  });

  testWidgets('展开动画中间帧：任意帧高下零溢出', (tester) async {
    await tester.pumpWidget(harness(open: false));
    await tester.pumpAndSettle();

    // 重新挂载 open=true 的面板，走 200ms 动画的中间帧
    await tester.pumpWidget(harness(open: true));
    final errors = await pumpFrames(tester, [
      const Duration(milliseconds: 1),
      const Duration(milliseconds: 30),
      const Duration(milliseconds: 80),
      const Duration(milliseconds: 150),
    ]);
    expect(errors, isEmpty, reason: '展开动画中间帧溢出（每帧 tight 高 < 内容全高）：${describe(errors)}');

    // 稳态基线：全高打开必须干净（今天就该通过，作对照）
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('收起动画中间帧：任意帧高下零溢出', (tester) async {
    await tester.pumpWidget(harness(open: true));
    await tester.pumpAndSettle();

    await tester.pumpWidget(harness(open: false));
    final errors = await pumpFrames(tester, [
      const Duration(milliseconds: 1),
      const Duration(milliseconds: 30),
      const Duration(milliseconds: 80),
      const Duration(milliseconds: 150),
    ]);
    expect(errors, isEmpty, reason: '收起动画中间帧溢出：${describe(errors)}');
  });

  testWidgets('开关循环全帧扫描：开→关→开 逐 16ms 帧零溢出', (tester) async {
    final steps = List.filled(13, const Duration(milliseconds: 16));

    await tester.pumpWidget(harness(open: false));
    var errors = await pumpFrames(tester, steps); // 关→开
    await tester.pumpWidget(harness(open: true));
    await tester.pumpAndSettle();

    await tester.pumpWidget(harness(open: false)); // 开→关
    errors = [...errors, ...await pumpFrames(tester, steps)];
    await tester.pumpWidget(harness(open: false));
    await tester.pumpAndSettle();

    await tester.pumpWidget(harness(open: true)); // 关→开
    errors = [...errors, ...await pumpFrames(tester, steps)];
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(errors, isEmpty, reason: '开关循环共 ${steps.length * 3} 帧存在溢出：${describe(errors)}');
  });
}
