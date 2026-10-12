import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/widgets/group_call_member_sheet.dart';

/// feat-call-group 5.1：群通话成员选择弹层 widget test。
/// 钉住：默认全选、可取消勾选、确认后 pop 回被选 userId 列表、无红屏。
void main() {
  Future<void> pumpSheet(WidgetTester tester, Future<void> Function(List<String>?) onResult) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () async {
                final result = await showModalBottomSheet<List<String>>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => const GroupCallMemberSheet(
                    mediaType: 1,
                    memberNames: {'1002': '张三', '1003': '李四'},
                  ),
                );
                await onResult(result);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('默认全选，确认后 pop 回全部成员 id', (tester) async {
    List<String>? popped;
    await pumpSheet(tester, (r) async => popped = r);

    // 默认全选：标题栏显示"已选 2 人"
    expect(find.text('已选 2 人'), findsOneWidget);

    await tester.tap(find.text('开始通话'));
    await tester.pumpAndSettle();

    expect(popped, ['1002', '1003']);
    expect(tester.takeException(), isNull); // 无红屏
  });

  testWidgets('取消勾选一人后确认，只返回勾选成员', (tester) async {
    List<String>? popped;
    await pumpSheet(tester, (r) async => popped = r);

    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 人'), findsOneWidget);

    await tester.tap(find.text('开始通话'));
    await tester.pumpAndSettle();

    expect(popped, ['1003']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('全部取消勾选后确认按钮禁用', (tester) async {
    await pumpSheet(tester, (_) async {});

    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('李四'));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 人'), findsOneWidget);

    // 全部取消后按钮禁用，点击不 pop
    final button = tester.widget<ElevatedButton>(
      find.ancestor(
        of: find.text('开始通话'),
        matching: find.byType(ElevatedButton),
      ),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('点取消 pop 回 null', (tester) async {
    List<String>? popped;
    await pumpSheet(tester, (r) async => popped = r);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(popped, isNull);
    expect(tester.takeException(), isNull);
  });
}
