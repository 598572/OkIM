import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_long_press.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_swipe_action.dart';

/// 真实拖动模拟：tester.drag 单次 moveBy 会被 drag recognizer 的 touchSlop
/// 消耗（18px 内不产生 onDragUpdate），展开态从未真正达成——测试假绿。
/// 分两步 move：第一步超 slop 触发 onStart（pending 清零），第二步产生
/// 实际 onDragUpdate 累计位移。
Future<void> _swipeBy(WidgetTester tester, Finder target, double dx,
    {double? step1}) async {
  final gesture = await tester.startGesture(tester.getCenter(target));
  await gesture.moveBy(Offset(step1 ?? -60, 0));
  await tester.pump();
  await gesture.moveBy(Offset(dx, 0));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  group('OkSwipeAction', () {
    testWidgets('默认渲染删除按钮层，静止时不可见（前景盖住）', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 72,
              child: OkSwipeAction(
                child: SizedBox.expand(),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('删除'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('拖拽超阈值松手吸附展开，点删除按钮收起并回调', (tester) async {
      var deleted = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 72,
              child: OkSwipeAction(
                actions: [
                  OkSwipeActionItem(label: '删除', onTap: () => deleted++),
                ],
                child: Container(
                  color: Colors.white,
                  alignment: Alignment.center,
                  child: const Text('会话行'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      // 真实拖动向左 120px（onDragUpdate 累计 -60，超过 44 阈值）松手
      await _swipeBy(tester, find.text('会话行'), -60);
      expect(tester.takeException(), isNull);
      // 展开态点删除钮
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(deleted, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('拖拽不足阈值弹回（删除钮不可达）', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 72,
              child: OkSwipeAction(
                child: Container(
                  color: Colors.white,
                  alignment: Alignment.center,
                  child: const Text('会话行'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      // onDragUpdate 累计 -30（不足 44 阈值）→ 弹回
      await _swipeBy(tester, find.text('会话行'), -30);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('展开态点主体：只收起不触发子层点击（防误触删除/误导航）', (tester) async {
      // 回归：前景无 tap 时展开态点主体直穿子层 InkWell——返回列表行仍展开
      // （ValueKey 保活），且右 88px 删除钮热区下个点击误触发删除。
      var deleted = 0;
      var childTapped = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 72,
              child: OkSwipeAction(
                actions: [
                  OkSwipeActionItem(label: '删除', onTap: () => deleted++),
                ],
                child: GestureDetector(
                  onTap: () => childTapped++,
                  child: Container(
                    color: Colors.white,
                    alignment: Alignment.center,
                    child: const Text('会话行'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      // 滑开（展开态）
      await _swipeBy(tester, find.text('会话行'), -60);
      // 展开态点主体 → 只收起：不触发子层 onTap、不触发删除
      // 落点被前景层命中（子层被 AbsorbPointer 吸收），warnIfMissed 消噪
      await tester.tap(find.text('会话行'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(childTapped, 0);
      expect(deleted, 0);
      // 收起后（AbsorbPointer 释放）再次点击 → 正常触发子层
      await tester.tap(find.text('会话行'));
      await tester.pumpAndSettle();
      expect(childTapped, 1);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('OkLongPress', () {
    testWidgets('按住 400ms 触发长按回调', (tester) async {
      var longPressed = 0;
      var tapped = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: OkLongPress(
            onLongPressStart: () => longPressed++,
            onTap: () => tapped++,
            child: const SizedBox(width: 100, height: 100),
          ),
        ),
      ));
      final center = find.byType(OkLongPress);
      await tester.press(center);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SizedBox()),
      )); // 抬手（换树模拟松开）
      expect(longPressed, 1);
      expect(tapped, 0);
    });

    testWidgets('短按走 onTap，不触发长按', (tester) async {
      var longPressed = 0;
      var tapped = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: OkLongPress(
            onLongPressStart: () => longPressed++,
            onTap: () => tapped++,
            child: const SizedBox(width: 100, height: 100),
          ),
        ),
      ));
      await tester.tap(find.byType(OkLongPress));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tapped, 1);
      expect(longPressed, 0);
    });

    testWidgets('长按触发后位移再抬手：不取消、不误触发 onTap（防菜单+跳转叠加）',
        (tester) async {
      var longPressed = 0;
      var tapped = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: OkLongPress(
            onLongPressStart: () => longPressed++,
            onTap: () => tapped++,
            child: const SizedBox(width: 200, height: 200),
          ),
        ),
      ));
      final center = find.byType(OkLongPress);
      // 按住超过 400ms 触发长按
      final gesture = await tester.startGesture(tester.getCenter(center));
      await tester.pump(const Duration(milliseconds: 450));
      expect(longPressed, 1);
      // 长按已触发后继续位移（模拟菜单弹出后手指滑动）→ 不应取消
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 100));
      // 抬手 → 不应触发 onTap（菜单已弹出，防与跳转叠加）
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tapped, 0);
      expect(longPressed, 1);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SizedBox()),
      )); // 销毁树防 pending timer
    });

    testWidgets('位移超 12px 取消长按，但 <18px 滑距抬手仍走 onTap（照稿 moved 非 drag）',
        (tester) async {
      // 回归：曾用 _moved 标记吞掉 onTap——位移 13-17px（tap 手势仍存活）
      // 抬手即「点击没反应」；按设计稿 up() moved 但非 drag 仍 openChat。
      var longPressed = 0;
      var tapped = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: OkLongPress(
            onLongPressStart: () => longPressed++,
            onTap: () => tapped++,
            child: const SizedBox(width: 200, height: 200),
          ),
        ),
      ));
      final center = find.byType(OkLongPress);
      // 按下后缓慢位移 14px（>12 取消阈值、<18 系统滑距）
      final gesture = await tester.startGesture(tester.getCenter(center));
      await tester.pump(const Duration(milliseconds: 50)); // 等 tapDown 注册
      await gesture.moveBy(const Offset(14, 0));
      await tester.pump(const Duration(milliseconds: 450)); // 已过 400ms
      expect(longPressed, 0); // 位移取消长按 timer，不弹菜单
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tapped, 1); // tap 手势存活，抬手正常触发 onTap
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SizedBox()),
      ));
    });

    testWidgets('位移超 18px 滑距（drag 赢 arena）：不触发长按也不触发 onTap',
        (tester) async {
      var longPressed = 0;
      var tapped = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: OkLongPress(
            onLongPressStart: () => longPressed++,
            onTap: () => tapped++,
            child: const SizedBox(width: 200, height: 200),
          ),
        ),
      ));
      final center = find.byType(OkLongPress);
      final gesture = await tester.startGesture(tester.getCenter(center));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveBy(const Offset(30, 0)); // 超系统滑距 → tap cancel
      await tester.pump(const Duration(milliseconds: 450));
      expect(longPressed, 0);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tapped, 0); // drag 消费了手势，点击不触发
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SizedBox()),
      ));
    });

    testWidgets('非原点布局下 1px 微抖抬手仍触发 onTap（回归：坐标混用吞点击）',
        (tester) async {
      // 回归：onPointerMove 曾用 e.position（局部坐标）与 _startPos
      //（onTapDown 的 globalPosition，全局坐标）直接相减——只要组件不在
      // 屏幕原点，真机手指 1px 微抖即被算作超距取消，点击整体失灵。
      // 组件放非原点（left:40/top:80），修复前本用例必红。
      var tapped = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.only(left: 40, top: 80),
            child: OkLongPress(
              onLongPressStart: () {},
              onTap: () => tapped++,
              child: const SizedBox(width: 200, height: 200),
            ),
          ),
        ),
      ));
      final center = find.byType(OkLongPress);
      final gesture = await tester.startGesture(tester.getCenter(center));
      await tester.pump(const Duration(milliseconds: 50)); // 等 tapDown 注册
      // 手指 1px 微抖（12px 阈值内，正常点按场景）
      await gesture.moveBy(const Offset(1, 0));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tapped, 1); // 微抖不应吞掉点击
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SizedBox()),
      ));
    });
  });

  group('OkSwipeAction 全局互斥 (CH7W-038)', () {
    // 左滑 A 展开后再左滑 B，A 必须自动收回（static 当前展开实例互斥）
    testWidgets('新展开会收回已展开项', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 72,
                child: OkSwipeAction(
                  child: Container(
                    color: Colors.white,
                    alignment: Alignment.center,
                    child: const Text('会话A'),
                  ),
                ),
              ),
              SizedBox(
                height: 72,
                child: OkSwipeAction(
                  child: Container(
                    color: Colors.white,
                    alignment: Alignment.center,
                    child: const Text('会话B'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();

      // 左滑 A 展开
      await _swipeBy(tester, find.text('会话A'), -600);
      expect(
        _tx(tester, find.ancestor(
          of: find.text('会话A'),
          matching: find.byType(AnimatedContainer),
        )),
        Offset(-88, 0),
      );

      // 左滑 B 展开：A 必须自动收回（互斥）
      await _swipeBy(tester, find.text('会话B'), -600);
      expect(
        _tx(tester, find.ancestor(
          of: find.text('会话B'),
          matching: find.byType(AnimatedContainer),
        )),
        Offset(-88, 0),
      );
      expect(
        _tx(tester, find.ancestor(
          of: find.text('会话A'),
          matching: find.byType(AnimatedContainer),
        )),
        Offset.zero,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('展开态点击主体收起后，其他项可正常再展开', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 72,
                child: OkSwipeAction(
                  child: Container(
                    color: Colors.white,
                    alignment: Alignment.center,
                    child: const Text('会话A'),
                  ),
                ),
              ),
              SizedBox(
                height: 72,
                child: OkSwipeAction(
                  child: Container(
                    color: Colors.white,
                    alignment: Alignment.center,
                    child: const Text('会话B'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();

      await _swipeBy(tester, find.text('会话A'), -600);
      // 展开态点主体 → 收起
      await tester.tap(find.text('会话A'));
      await tester.pumpAndSettle();
      expect(
        _tx(tester, find.ancestor(
          of: find.text('会话A'),
          matching: find.byType(AnimatedContainer),
        )),
        Offset.zero,
      );
      // 互斥 static 已清：B 可正常展开
      await _swipeBy(tester, find.text('会话B'), -600);
      expect(
        _tx(tester, find.ancestor(
          of: find.text('会话B'),
          matching: find.byType(AnimatedContainer),
        )),
        Offset(-88, 0),
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });
  });
}

/// 读 AnimatedContainer 的 transform 平移量（A/B 两个实例各自取祖先）
Offset _tx(WidgetTester tester, Finder f) {
  final container = tester.widget<AnimatedContainer>(f);
  final matrix = container.transform as Matrix4;
  final t = matrix.getTranslation();
  return Offset(t.x, t.y);
}
