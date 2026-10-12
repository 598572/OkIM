import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// REQ-FIX-001 / fix-chat-write-feedback §5 位置消息点击无反应
/// 根因(im-debug 2026-08-07)：message_bubble.dart _buildLocationContent()
/// 为纯静态占位、无任何 onTap；气泡唯一 onTap 仅处理失败重发。
/// 本测试钉契约：点击位置消息应能查看地址详情。
ChatMessage _locationMessage({
  String address = '北京市朝阳区某街道',
  double lat = 40.14,
  double lng = 116.27,
}) {
  return ChatMessage(
    clientMsgId: 'c-1',
    msgId: 's-1',
    content: jsonEncode({'address': address, 'lat': lat, 'lng': lng}),
    fromUserId: 'u1',
    toUserId: 'u2',
    type: MessageType.location.code,
    status: MessageStatus.serverReceived,
    timestamp: DateTime(2026, 8, 7, 12, 0),
    chatId: '100-1-1',
  );
}

void main() {
  testWidgets('位置消息点击应弹出地址详情', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(message: _locationMessage(), isMe: false),
        ),
      ),
    );

    // 位置消息已渲染
    expect(find.byIcon(Icons.location_on), findsOneWidget);

    // 点击位置内容
    await tester.tap(find.byIcon(Icons.location_on));
    await tester.pumpAndSettle();

    // 期望：弹出详情对话框，含完整地址
    // 修复前：_buildLocationContent 无 onTap → 点击无反应 → 此断言失败 (RED)
    // 修复后：onTap 弹 AlertDialog 显示地址 → 通过 (GREEN)
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('北京市朝阳区某街道'), findsWidgets);
  });

  // 回归：真机红屏根因——content 里 lat/lng 是字符串时，修复前的 `as num?` 抛 CastError。
  testWidgets('位置消息 lat/lng 为字符串时不崩溃且可点击（回归保护）', (tester) async {
    final msg = ChatMessage(
      clientMsgId: 'c-str',
      msgId: 's-str',
      content: jsonEncode({'address': '某地', 'lat': '40.14', 'lng': '116.27'}),
      fromUserId: 'u1',
      toUserId: 'u2',
      type: MessageType.location.code,
      status: MessageStatus.serverReceived,
      timestamp: DateTime(2026, 8, 7, 12, 0),
      chatId: '100-1-1',
    );
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(body: MessageBubble(message: msg, isMe: false)),
      ),
    );
    // 字符串 lat/lng 不应抛 CastError（修复前 _buildLocationContent 的 `as num?` 会崩 = 红屏）
    expect(find.byIcon(Icons.location_on), findsOneWidget);
    await tester.tap(find.byIcon(Icons.location_on));
    await tester.pumpAndSettle();
    // _toNumDouble 把 '40.14' 解析成 40.14，点击仍弹详情
    expect(find.byType(AlertDialog), findsOneWidget);
  });
}
