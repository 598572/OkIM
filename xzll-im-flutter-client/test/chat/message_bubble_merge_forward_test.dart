import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// 合并转发卡片摘要（message_bubble 内前 3 条）：
/// 修复前 summaries.add('$nick: $content') 把原始 JSON 拼进摘要；
/// 修复后各类型显示真实形态。
void main() {
  ChatMessage _mergeForward(List<Map<String, dynamic>> items) {
    return ChatMessage(
      clientMsgId: 'c-mf',
      msgId: 's-mf',
      content: jsonEncode({
        'title': '聊天记录',
        'msgCount': items.length,
        'messages': items,
      }),
      fromUserId: 'u1',
      toUserId: 'u2',
      type: MessageType.mergeForward.code,
      status: MessageStatus.serverReceived,
      timestamp: DateTime(2026, 8, 19, 12, 0),
      chatId: '100-1-1',
    );
  }

  testWidgets('合并转发卡片摘要：图片条目显示 [图片]、文本显示原文、不泄漏 JSON', (tester) async {
    final msg = _mergeForward([
      {
        'nickname': '张三',
        'content': jsonEncode({'url': 'http://x/1.png'}),
        'msgFormat': 4,
      },
      {'nickname': '李四', 'content': '早上好'},
    ]);
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(body: MessageBubble(message: msg, isMe: false)),
      ),
    );

    expect(find.textContaining('张三: [图片]'), findsOneWidget);
    expect(find.textContaining('李四: 早上好'), findsOneWidget);
    expect(find.textContaining('http://'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('合并转发卡片摘要：语音条目显示 [语音] Xs', (tester) async {
    final msg = _mergeForward([
      {
        'nickname': '王五',
        'content': jsonEncode({'duration': 6, 'url': 'a.m4a'}),
        'msgFormat': 2,
      },
    ]);
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(body: MessageBubble(message: msg, isMe: false)),
      ),
    );

    expect(find.textContaining('王五: [语音] 6s'), findsOneWidget);
    expect(find.textContaining('a.m4a'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
