import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xzll_im_flutter_client/widgets/ok/ok_markdown_text.dart';

void main() {
  Future<void> pump(WidgetTester tester, String text) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: OkMarkdownText(''))),
      ),
    );
    // 单独泵入目标文本（避免重复 build 断言复杂化）
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: OkMarkdownText(text)),
        ),
      ),
    );
    await tester.pump();
  }

  group('OkMarkdownText 轻量渲染', () {
    testWidgets('标题/列表/粗体/行内代码/分隔线 无异常渲染', (tester) async {
      await pump(tester, '## 周六安排\n- **集合**：八点西门\n- 装备：`登山鞋`\n---\n1. 买保险');
      expect(tester.takeException(), isNull);
      expect(find.text('周六安排'), findsOneWidget);
      expect(find.textContaining('集合'), findsWidgets);
      expect(find.textContaining('•'), findsWidgets);
      expect(find.textContaining('买保险'), findsOneWidget);
    });

    testWidgets('粗体语义剥离星号（不直出源码）', (tester) async {
      await pump(tester, '这是**重点**内容');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('**'), findsNothing);
      expect(find.textContaining('重点'), findsOneWidget);
    });

    testWidgets('未闭合标记按普通文本容错（流式半截语法不崩）', (tester) async {
      await pump(tester, '正在生成**重点\n- 未完');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('**'), findsWidgets, reason: '未闭合粗体原样显示');
    });

    testWidgets('引用行与空行正常', (tester) async {
      await pump(tester, '> 引用内容\n\n正文');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('引用内容'), findsOneWidget);
    });
  });

  group('round-5 排版升级：表格渲染与小节标题', () {
    testWidgets('GFM 表格真渲染：表头/数据行可见，分隔行不直出', (tester) async {
      await pump(tester, '| 群名 | 成员数 |\n|---|---|\n| 测试群聊001 | 10 |\n| 测试群聊008 | 4 |');
      expect(tester.takeException(), isNull);
      expect(find.text('群名'), findsOneWidget, reason: '表头渲染');
      expect(find.text('测试群聊001'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
      expect(find.textContaining('---'), findsNothing,
          reason: '|---| 分隔行不得原文直出');
      // 表格结构：Table widget 真渲染（非文本行）
      expect(find.byType(Table), findsOneWidget);
    });

    testWidgets('表格横向滚动：窄屏多列不溢出', (tester) async {
      await pump(tester,
          '| 群名 | 成员数 | 群主 | 建群时间 | 是否启用群助手 | 备注 |\n|---|---|---|---|---|---|\n| 很长很长的群名称测试 | 10 | 张三 | 2026-10-07 | 是 | 备注内容也很长 |');
      expect(tester.takeException(), isNull,
          reason: '横向滚动兜底，多列表格不得 RenderFlex 溢出');
      expect(find.byType(Scrollable), findsWidgets);
    });

    testWidgets('整行加粗升级为小节标题（色条+主色，层级醒目）', (tester) async {
      await pump(tester, '**预算上限：资料不一致**\n正文内容');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('预算上限：资料不一致'), findsOneWidget);
      expect(find.textContaining('**'), findsNothing);
    });

    testWidgets('行内粗体（非整行）保持正文内加粗，不升级小节', (tester) async {
      await pump(tester, '这是**重点**内容');
      expect(tester.takeException(), isNull);
      // 升级版用色条 Container 表达小节标题；行内粗体不应产生该结构
      expect(find.byType(Container), findsNothing,
          reason: '行内粗体不加色条小节容器');
    });
  });
}
