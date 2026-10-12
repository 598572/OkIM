import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// feat-call-group 8.1：群通话 CALL_MSG（payload 含 groupId）气泡渲染。
/// 文案走 MessageType.getCallSummary（单测已钉），此处钉 UI：
/// 「群通话」前缀居中渲染 + 群图标 + 无红屏（takeException）。
ChatMessage _callMessage(String content) {
  return ChatMessage(
    clientMsgId: 'c-1',
    msgId: 's-1',
    content: content,
    fromUserId: '1001',
    toUserId: '888001',
    type: MessageType.call.code,
    status: MessageStatus.unRead,
    timestamp: DateTime(2026, 8, 14, 10, 0),
    chatId: '100-2-888001',
  );
}

void main() {
  testWidgets('群通话未接来电：居中渲染「群通话未接来电」+ 群图标，无异常', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: _callMessage(jsonEncode({
              'callId': '123',
              'status': 3,
              'duration': 0,
              'mediaType': 1,
              'groupId': '888001',
              'callerId': '1001',
              'reason': 3,
            })),
            isMe: false,
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('群通话未接来电'), findsOneWidget);
    expect(find.byIcon(Icons.groups), findsOneWidget);
  });

  testWidgets('群通话已结束有时长：渲染「群通话 MM:SS」', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: _callMessage(jsonEncode({
              'callId': '123',
              'status': 2,
              'duration': 65,
              'mediaType': 2,
              'groupId': '888001',
              'callerId': '1001',
            })),
            isMe: true,
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('群通话 01:05'), findsOneWidget);
  });

  // 回归：单聊通话消息不进群分支（电话图标 + 无前缀文案）
  testWidgets('单聊通话消息回归：电话图标 +「未接来电」', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: _callMessage(jsonEncode({
              'callId': '123',
              'status': 3,
              'duration': 0,
              'mediaType': 1,
              'callerId': '1001',
              'calleeId': '1002',
              'reason': 3,
            })),
            isMe: false,
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('未接来电'), findsOneWidget);
    expect(find.byIcon(Icons.phone_outlined), findsOneWidget);
    expect(find.byIcon(Icons.groups), findsNothing);
  });
}
