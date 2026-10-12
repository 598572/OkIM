import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// 群已读人数文案：分母必须排除发送者本人（feat-group-read-count）。
/// 3 人群 A 发消息、B/C 已读 → 气泡应显示「2/2 已读」而非「2/3 已读」
/// （服务端 readCount 已排除发送者，只有展示层分母多算了发送者自己）。
ChatMessage _meGroupMessage({int? readCount}) {
  return ChatMessage(
    clientMsgId: 'c-1',
    msgId: 's-1',
    content: 'hi',
    fromUserId: 'u1',
    toUserId: 'g1',
    type: 1,
    status: MessageStatus.serverReceived,
    timestamp: DateTime(2026, 8, 19, 12, 0),
    chatId: '100-2-g1',
    readCount: readCount,
  );
}

void main() {
  testWidgets('3 人群 A 发消息、B/C 已读 → 显示 2/2 已读（分母排除发送者）', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: _meGroupMessage(readCount: 2),
            isMe: true,
            isGroupChat: true,
            memberCount: 3, // 含发送者 A 的群成员数
          ),
        ),
      ),
    );
    // 修复前：memberCount=3 直接作分母 → '2/3 已读' (RED)
    // 修复后：分母 (memberCount-1)=2 → '2/2 已读' (GREEN)
    expect(find.text('2/2 已读'), findsOneWidget);
    expect(find.text('2/3 已读'), findsNothing);
  });

  testWidgets('memberCount 为空时兜底显示 N 已读，不崩溃', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: _meGroupMessage(readCount: 2),
            isMe: true,
            isGroupChat: true,
            memberCount: null,
          ),
        ),
      ),
    );
    expect(find.text('2 已读'), findsOneWidget);
  });

  testWidgets('全员已读 3 人群 → 显示 2/2 已读', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: _meGroupMessage(readCount: 2),
            isMe: true,
            isGroupChat: true,
            memberCount: 3,
          ),
        ),
      ),
    );
    expect(find.text('2/2 已读'), findsOneWidget);
  });
}
