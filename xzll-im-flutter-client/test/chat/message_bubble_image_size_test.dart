import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// CH7W-040：图片/视频消息按原始宽高比等比缩放渲染，
/// 无宽高信息时保持 200×200 兜底且不崩。
ChatMessage _mediaMsg(String typeContent, {int type = 4}) {
  // type: 4=image 5=video（MessageType.image.code / video.code，非 const 不能做默认值）
  return ChatMessage(
    clientMsgId: 'c1',
    msgId: 's1',
    content: typeContent,
    fromUserId: '1002',
    toUserId: '1001',
    type: type,
    status: MessageStatus.serverReceived,
    timestamp: DateTime(2026, 8, 19, 12, 0),
    chatId: '100-1-1001-1002',
  );
}

Widget _wrap(ChatMessage message) => MaterialApp(
  home: Scaffold(
    body: MessageBubble(
      message: message,
      isMe: false,
      otherAvatarUrl: '',
      otherDisplayName: '对方',
    ),
  ),
);

/// 断言树中存在指定尺寸的 SizedBox（图片/视频外层盒）
void expectSizedBox(WidgetTester tester, double w, double h) {
  expect(
    find.byWidgetPredicate(
      (widget) => widget is SizedBox && widget.width == w && widget.height == h,
    ),
    findsOneWidget,
    reason: '应存在 ${w.toInt()}×${h.toInt()} 的媒体盒',
  );
}

void main() {
  testWidgets('图片 contentJson 带 width/height：按比例 800×600 → 240×180', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        _mediaMsg(
          jsonEncode({
            'url': 'http://x/1.png',
            'thumbnailUrl': 'http://x/t.png',
            'width': 800,
            'height': 600,
          }),
        ),
      ),
    );
    await tester.pump();
    expectSizedBox(tester, 240, 180);
    expect(tester.takeException(), isNull);
  });

  testWidgets('图片 width/height 为字符串（服务端容错）：仍按比例渲染', (tester) async {
    await tester.pumpWidget(
      _wrap(
        _mediaMsg(
          jsonEncode({
            'url': 'http://x/1.png',
            'width': '600',
            'height': '800',
          }),
        ),
      ),
    );
    await tester.pump();
    expectSizedBox(tester, 180, 240);
    expect(tester.takeException(), isNull);
  });

  testWidgets('图片无宽高信息：200×200 兜底不崩', (tester) async {
    await tester.pumpWidget(
      _wrap(
        _mediaMsg(
          jsonEncode({
            'url': 'http://x/1.png',
            'thumbnailUrl': 'http://x/t.png',
          }),
        ),
      ),
    );
    await tester.pump();
    expectSizedBox(tester, 200, 200);
    expect(tester.takeException(), isNull);
  });

  testWidgets('本地缩略图路径存在但文件缺失：不崩，兜底 200×200', (tester) async {
    await tester.pumpWidget(
      _wrap(
        _mediaMsg(
          jsonEncode({
            'url': 'http://x/1.png',
            'localThumbnailPath': '/nonexistent/no_such_file.png',
          }),
        ),
      ),
    );
    await tester.pump();
    expectSizedBox(tester, 200, 200);
    expect(tester.takeException(), isNull);
  });

  testWidgets('视频带宽高：240×180 按比例渲染', (tester) async {
    await tester.pumpWidget(
      _wrap(
        _mediaMsg(
          jsonEncode({
            'url': 'http://x/1.mp4',
            'thumbnailUrl': 'http://x/vt.png',
            'duration': 12,
            'width': 800,
            'height': 600,
          }),
          type: 5, // MessageType.video.code
        ),
      ),
    );
    await tester.pump();
    expectSizedBox(tester, 240, 180);
    expect(tester.takeException(), isNull);
  });

  testWidgets('视频无宽高信息：200×200 兜底不崩', (tester) async {
    await tester.pumpWidget(
      _wrap(
        _mediaMsg(
          jsonEncode({
            'url': 'http://x/1.mp4',
            'thumbnailUrl': 'http://x/vt.png',
          }),
          type: MessageType.video.code,
        ),
      ),
    );
    await tester.pump();
    expectSizedBox(tester, 200, 200);
    expect(tester.takeException(), isNull);
  });
}
