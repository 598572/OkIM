import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

void main() {
  testWidgets('OkToast.showToast 渲染文案，2s 后自动消失', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    OkToast.showToast('已置顶');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('已置顶'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('已置顶'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('已置顶'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('OkToast err 变体带红底叉图标，新 toast 顶掉旧 toast', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    OkToast.showToast('第一条');
    await tester.pump();
    expect(find.text('第一条'), findsOneWidget);
    OkToast.showToast('失败提示', err: true);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('第一条'), findsNothing);
    expect(find.text('失败提示'), findsOneWidget);
    final icon = tester.widget<Icon>(find.byType(Icon).first);
    expect(icon.color, isNot(null));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('失败提示'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('OkSnackbar.show 渲染文案+action，点 action 回调并关闭', (tester) async {
    var acted = 0;
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    OkSnackbar.show('已删除「阿伟」', '撤销', () => acted++);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('已删除「阿伟」'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(acted, 1);
    expect(find.text('已删除「阿伟」'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('OkSnackbar 3.5s 自动消失', (tester) async {
    var acted = 0;
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    OkSnackbar.show('已删除', '撤销', () => acted++);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('已删除'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('已删除'), findsNothing);
    expect(acted, 0); // 超时关闭不触发 action
    await tester.pumpWidget(const SizedBox());
  });
}
