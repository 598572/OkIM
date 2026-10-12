import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// CH7W-006：引用条显示昵称而非裸 userId（渲染端解析 + 正文前缀剥离）。
/// CH7W-017：emoji 昵称头像完整显示（characters.first，不切半个 emoji）。
ChatMessage _replyMessage({
  String? replyToUser = '9002',
  String? replyToContent = '早上好',
}) {
  return ChatMessage(
    clientMsgId: 'c1',
    msgId: 's1',
    content: '收到',
    fromUserId: '1001',
    toUserId: '9001',
    type: 1,
    status: MessageStatus.serverReceived,
    timestamp: DateTime(2026, 8, 19, 12, 0),
    chatId: '100-2-9001',
    replyToMsgId: 'r1',
    replyToContent: replyToContent,
    replyToUser: replyToUser,
  );
}

Widget _wrap(ChatMessage message, {String? replyToUserName}) {
  return GetMaterialApp(
    home: Scaffold(
      body: MessageBubble(
        message: message,
        isMe: false,
        replyToUserName: replyToUserName,
      ),
    ),
  );
}

void main() {
  testWidgets('群聊引用条显示昵称而非数字 userId', (tester) async {
    await tester.pumpWidget(
      _wrap(_replyMessage(), replyToUserName: '林哥'),
    );
    expect(find.text('林哥'), findsOneWidget);
    expect(find.text('9002'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('正文带「昵称: 」前缀时剥离，避免与标题行重复', (tester) async {
    await tester.pumpWidget(
      _wrap(
        _replyMessage(
          replyToContent: '林哥: [图片]',
        ),
        replyToUserName: '林哥',
      ),
    );
    expect(find.text('林哥'), findsOneWidget); // 仅标题行一处
    expect(find.text('[图片]'), findsOneWidget);
    expect(find.textContaining('林哥: [图片]'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未传解析昵称时标题行不显示（旧消息无缓存场景）', (tester) async {
    await tester.pumpWidget(_wrap(_replyMessage()));
    expect(find.text('早上好'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('emoji 开头昵称的头像显示完整首个 emoji，无异常', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: makeEmojiFromMessage(),
            isMe: false,
            otherDisplayName: '😀😀',
          ),
        ),
      ),
    );
    // 头像首字符 = 完整 emoji（修复前 [0] 截出半个，渲染出现 � 或异常）
    expect(find.text('😀'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

ChatMessage makeEmojiFromMessage() {
  return ChatMessage(
    clientMsgId: 'c-e',
    msgId: 's-e',
    content: 'hi',
    fromUserId: '9002',
    toUserId: '9001',
    type: 1,
    status: MessageStatus.serverReceived,
    timestamp: DateTime(2026, 8, 19, 12, 0),
    chatId: '100-2-9001',
  );
}
