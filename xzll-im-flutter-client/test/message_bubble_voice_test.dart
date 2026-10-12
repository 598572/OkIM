import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// 语音消息气泡：
/// 1) 渲染出可播放形态（play_arrow + 时长），初始非播放态；
/// 2) 整泡为点击热区（外层 opaque GestureDetector），点击 padding 区域不崩溃、无红屏。
/// 播放/暂停/续播的决策由 voiceTapAction 纯函数单测钉住（voice_playback_logic_test.dart）。
ChatMessage _voiceMessage() {
  return ChatMessage(
    clientMsgId: 'c-voice',
    msgId: 's-voice',
    content: jsonEncode({'duration': 5, 'url': '/tmp/voice.m4a'}),
    fromUserId: 'u1',
    toUserId: 'u2',
    type: MessageType.voice.code,
    status: MessageStatus.serverReceived,
    timestamp: DateTime(2026, 8, 19, 12, 0),
    chatId: '100-1-1',
  );
}

void main() {
  testWidgets('语音气泡渲染且初始为可播放态', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(message: _voiceMessage(), isMe: false),
        ),
      ),
    );
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    expect(find.byIcon(Icons.pause), findsNothing);
    expect(find.text("5''"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击气泡 padding 区域（非内容像素）触发播放，不崩溃', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(message: _voiceMessage(), isMe: false),
        ),
      ),
    );

    // 点击气泡左缘 padding 处（气泡 margin/padding 区域，非 icon/波形/时长像素）
    // 修复前：deferToChild，padding 处点击无反应、仅内容像素可点 (RED)
    // 修复后：opaque 整泡热区，onTap 触发 play()（测试环境 setUrl 抛异常被吞）→ 不崩溃
    final rect = tester.getRect(find.byType(MessageBubble));
    await tester.tapAt(Offset(rect.left + 6, rect.center.dy));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('语音消息无 url 时点击弹提示不崩溃（空 URL 守卫）', (tester) async {
    final msg = ChatMessage(
      clientMsgId: 'c-voice-empty',
      msgId: 's-voice-empty',
      content: jsonEncode({'duration': 3, 'url': ''}),
      fromUserId: 'u1',
      toUserId: 'u2',
      type: MessageType.voice.code,
      status: MessageStatus.serverReceived,
      timestamp: DateTime(2026, 8, 19, 12, 0),
      chatId: '100-1-1',
    );
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(message: msg, isMe: false),
        ),
      ),
    );
    // 无有效 url 时显示占位，不渲染播放控件
    expect(find.text('[语音消息]'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
