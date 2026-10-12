import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';

void main() {
  group('OkSheet', () {
    testWidgets('show：标题 + 行项（icon/彩点/danger）+ 取消，点行返回 index',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => OkSheet.show(ctx,
                    title: '会话操作',
                    actions: const [
                      OkSheetAction(label: '置顶', icon: Icons.push_pin_outlined),
                      OkSheetAction(label: '消息免打扰', dotColor: OkColors.warning),
                      OkSheetAction(label: '删除', icon: Icons.delete_outline, danger: true),
                    ]),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('会话操作'), findsOneWidget);
      expect(find.text('置顶'), findsOneWidget);
      expect(find.text('消息免打扰'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('会话操作'), findsNothing); // sheet 关闭
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('行项 onTap 被执行（回归：曾只 pop 不执行 = 点击没反应）',
        (tester) async {
      // P0 回归：ok_sheet 曾只 pop(index) 不调 action.onTap，通讯录面板
      // 5 个动作/群聊入口全部「点击没反应」。钉住 onTap 调用。
      var tapped = '';
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => OkSheet.show(ctx,
                    actions: [
                      OkSheetAction(label: '发消息', onTap: () => tapped = '发消息'),
                      OkSheetAction(
                          label: '查看资料', onTap: () => tapped = '查看资料'),
                    ]),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看资料'));
      await tester.pumpAndSettle();
      expect(tapped, '查看资料'); // onTap 已执行
      expect(find.text('发消息'), findsNothing); // sheet 已关闭
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('showInput：输入框 + 取消/确定，确定返回 trim 后的值',
        (tester) async {
      String? confirmed;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  confirmed = await OkSheet.showInput(ctx,
                      title: '修改备注', hint: '输入备注名');
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('修改备注'), findsOneWidget);
      expect(find.text('确定'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '  老王  ');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(confirmed, '老王');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('showSwitches：开关行初始值正确，点击切换回调 true',
        (tester) async {
      bool? lastValue;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => OkSheet.showSwitches(ctx,
                    title: '消息通知',
                    rows: [
                      OkSheetSwitchRow(
                          label: '接收新消息通知',
                          value: true,
                          onChanged: (v) => lastValue = v),
                      const OkSheetSwitchRow(label: '声音', value: false),
                    ]),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('接收新消息通知'), findsOneWidget);
      expect(find.text('声音'), findsOneWidget);

      await tester.tap(find.text('接收新消息通知'));
      await tester.pumpAndSettle();
      expect(lastValue, false); // true → false
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('OkAlert', () {
    testWidgets('show：标题/正文/双按钮，确认返回 true、取消返回 false',
        (tester) async {
      bool? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await OkAlert.show(ctx,
                      title: '退出登录',
                      body: '退出后需要重新登录');
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('退出登录'), findsOneWidget);
      expect(find.text('退出后需要重新登录'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('确定'), findsOneWidget);

      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(result, isTrue);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('danger：确认按钮文案透传，返回 true', (tester) async {
      bool? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await OkAlert.danger(ctx,
                      title: '删除会话', body: '删除后聊天记录不可恢复', okLabel: '删除');
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('删除会话'), findsOneWidget);
      expect(find.text('删除后聊天记录不可恢复'), findsOneWidget);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
