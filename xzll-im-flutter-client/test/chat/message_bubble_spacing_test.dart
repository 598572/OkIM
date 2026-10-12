import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// CH7W-067：聊天记录上下间距过大，要求与通讯录观感对齐到合理范围。
///
/// 实测：普通气泡外层 margin top/bottom 各 4 → 相邻两条消息垂直净空 8px，
/// 叠加消息状态行后视觉更松。微信基准：连续消息间距约 4px。
/// 修法契约：margin 4→2（净空 8→4px），左右留白不动。
void main() {
  Get.testMode = true;

  ChatMessage msg(String id, {String fromUserId = '1001'}) => ChatMessage(
        clientMsgId: 'c_$id',
        msgId: id,
        content: 'hi',
        fromUserId: fromUserId,
        toUserId: '1002',
        type: MessageType.text.code,
        status: MessageStatus.serverReceived,
        timestamp: DateTime(2026, 8, 27, 12, 0),
        chatId: '100-1-1001-1002',
      );

  Widget bubbleWidget(String id, {bool isMe = true}) => MessageBubble(
        message: msg(id, fromUserId: isMe ? '1001' : '1002'),
        isMe: isMe,
        myAvatarUrl: '',
        otherAvatarUrl: '',
      );

  /// 气泡外层 Container：margin 横向是 (80,16)/(16,80) 非对称，全树唯一，
  /// 借此精确定位避免误抓气泡内层/头像容器
  List<Container> outerContainers(WidgetTester tester) =>
      tester
          .widgetList<Container>(find.byType(Container))
          .where((c) {
            final m = c.margin;
            return m is EdgeInsets && (m.left == 80 || m.right == 80);
          }).toList();

  testWidgets('我的消息：垂直 margin 收紧为 2（相邻净空 4px）', (tester) async {
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(body: bubbleWidget('m1')),
    ));
    final m = outerContainers(tester).single.margin! as EdgeInsets;
    expect(m.top, 2, reason: 'top margin 4→2');
    expect(m.bottom, 2, reason: 'bottom margin 4→2');
    expect(m.left, 80);
    expect(m.right, 16);
  });

  testWidgets('对方消息：同样收紧，左右留白不动', (tester) async {
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(body: bubbleWidget('o1', isMe: false)),
    ));
    final m = outerContainers(tester).single.margin! as EdgeInsets;
    expect(m.top, 2);
    expect(m.bottom, 2);
    expect(m.left, 16);
    expect(m.right, 80);
  });
}
