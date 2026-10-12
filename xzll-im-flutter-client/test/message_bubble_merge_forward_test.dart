import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// CH7W-055：合并转发卡片收发统一灰色。
/// 修复前：自己一侧卡片用 OkColors.primarySoft（#EBF7F0 选中行底色）+ 白字 + 无描边
/// —— 浅底白字不可读，观感「透明很不明显」；对方一侧是 grey[200] + 灰描边 + 深字。
/// 微信语义：聊天记录卡片无论收发都是灰底/白底带灰框，一眼可辨。
ChatMessage _mergeForwardMessage({required bool isMe}) {
  return ChatMessage(
    clientMsgId: 'c-mf-${isMe ? 'me' : 'other'}',
    msgId: 's-mf-${isMe ? 'me' : 'other'}',
    content: jsonEncode({
      'title': '聊天记录',
      'msgCount': 2,
      'messages': [
        {'nickname': '张三', 'content': '第一条'},
        {'nickname': '李四', 'content': '第二条'},
      ],
    }),
    fromUserId: isMe ? 'u1' : 'u2',
    toUserId: isMe ? 'u2' : 'u1',
    type: MessageType.mergeForward.code,
    status: MessageStatus.serverReceived,
    timestamp: DateTime(2026, 8, 19, 12, 0),
    chatId: '100-1-1',
  );
}

/// 卡片 Container：宽 220 是聊天记录卡片的独有标记（外层气泡是 margin/padding 布局）
Container _cardOf(WidgetTester tester) => tester.widget<Container>(
      find.byWidgetPredicate(
        (w) => w is Container && w.constraints?.maxWidth == 220,
      ),
    );

BoxDecoration _cardDecoration(WidgetTester tester) =>
    _cardOf(tester).decoration! as BoxDecoration;

Future<void> _pump(WidgetTester tester, {required bool isMe}) async {
  await tester.pumpWidget(
    GetMaterialApp(
      home: Scaffold(
        body: MessageBubble(message: _mergeForwardMessage(isMe: isMe), isMe: isMe),
      ),
    ),
  );
}

void main() {
  testWidgets('自己发出的合并转发卡片：灰色底 + 灰描边 + 深色标题（CH7W-055）', (tester) async {
    await _pump(tester, isMe: true);

    final deco = _cardDecoration(tester);
    // 修复前：OkColors.primarySoft 极浅粉绿 → 与绿气泡几乎无区分（RED）
    expect(deco.color, Colors.grey[200],
        reason: '卡片底色必须与对方侧一致的灰色，不再用 primarySoft 选中行底色');
    // 修复前：isMe 时 border 为 null（RED）
    expect(deco.border, isNotNull, reason: '自己一侧卡片也必须有灰描边');

    // 修复前：isMe 时标题白字压在近白底上（RED）
    final title = tester.widget<Text>(find.text('聊天记录'));
    expect(title.style!.color, isNot(Colors.white),
        reason: '卡片内文字必须是深色，不能是白字');
  });

  testWidgets('对方发来的合并转发卡片：灰色底 + 灰描边（回归，保持现状）', (tester) async {
    await _pump(tester, isMe: false);

    final deco = _cardDecoration(tester);
    expect(deco.color, Colors.grey[200]);
    expect(deco.border, isNotNull);
  });

  testWidgets('合并转发卡片收发底色一致：同色同描边（CH7W-055）', (tester) async {
    await _pump(tester, isMe: true);
    final sent = _cardDecoration(tester);
    await _pump(tester, isMe: false);
    final received = _cardDecoration(tester);

    expect(sent.color, received.color,
        reason: '自己与对方发来的卡片必须同底同描边，观感统一');
    expect(sent.border, isNotNull);
  });
}
