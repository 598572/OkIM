import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/screens/chat/forward_message_view.dart';

/// CH7W-022 转发选择器预览卡片底色：grey[50] 近白不可见 → 加深对齐
/// message_bubble 合并转发气泡（grey[200]）。
ChatMessage _textMsg(String id, String content) => ChatMessage(
      clientMsgId: 'c_$id',
      msgId: id,
      content: content,
      fromUserId: 'u2',
      toUserId: 'me',
      type: 1,
      timestamp: DateTime(2026, 8, 20, 10, 30),
      chatId: '100-me-u2',
      fromNickname: '阿伟',
    );

void main() {
  testWidgets('转发预览卡片底色为 grey[200]（对齐合并转发气泡，非近白不可见）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.put(AppData());
    addTearDown(Get.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () =>
                    ForwardMessageView.show(context, message: _textMsg('1', '周五晚 8 点老地方见')),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 预览卡片渲染
    expect(find.text('转发给...'), findsOneWidget);
    expect(find.text('周五晚 8 点老地方见'), findsOneWidget);

    // 卡片 = 底色 grey[200] + r10 圆角 + 描边（grey.shade300，底 grey[200] 上可见）
    final cards = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) {
          final d = c.decoration;
          return d is BoxDecoration &&
              d.color == Colors.grey[200] &&
              d.borderRadius == BorderRadius.circular(10);
        })
        .toList();
    expect(cards, isNotEmpty,
        reason: '转发预览卡片应使用 grey[200] 底色（对齐 message_bubble 合并转发气泡）');

    // 复核修复批 P2：描边不得与底色同色（原 grey.shade200 在 grey[200] 底上不可见）
    final deco = cards.first.decoration as BoxDecoration;
    final border = deco.border as Border;
    expect(border.top.color, Colors.grey.shade300,
        reason: '预览卡片描边应为 grey.shade300（对齐 message_bubble.dart 气泡描边）');
    expect(tester.takeException(), isNull);
  });
}
