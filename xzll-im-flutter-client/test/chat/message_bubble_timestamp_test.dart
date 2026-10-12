import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_message_list_body.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_deliv_state.dart';

import '../helpers/chat_logic_test_helper.dart';

/// CH7W-039：每条消息下方都显示时间戳 → 视觉噪音。
/// 修：与 5 分钟分割线共用 TimeDividerPolicy——分割线后第一条消息显示时间，
/// 连续消息隐藏（已读/失败态的状态行保留）。
///
/// 列表行为：12:00 → 12:01 连续（<5min）第二条不显示气泡时间；
/// 12:01 → 12:10 跨分割线显示（分割线 + 气泡时间）。
class MockIMSDKManager extends Mock implements IMSDKManager {}

ChatMessage _msg(String msgId, DateTime t, {String fromUserId = '1002'}) {
  return ChatMessage(
    clientMsgId: 'c_$msgId',
    msgId: msgId,
    content: 'hi',
    fromUserId: fromUserId,
    toUserId: '1001',
    type: 1,
    status: MessageStatus.serverReceived,
    timestamp: t,
    chatId: '100-1-1001-1002',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockIMSDKManager mockSdk;
  late ChatLogic logic;

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');
    final appData = AppData()..user.value = testUser();
    mockSdk = MockIMSDKManager();
    logic = ChatLogic(imSdkManager: mockSdk, appData: appData);
    logic.conversation = c2cConversation();
  });
  tearDown(() => Get.reset());

  Widget wrapBody(Widget child) => GetMaterialApp(
    home: Scaffold(body: SizedBox(width: 600, height: 800, child: child)),
  );

  ChatMessageListBody buildListBody() => ChatMessageListBody(
    controller: logic,
    onLongPressMessage: (_, __) {},
    onReplyQuoteTap: (_) {},
    extractImageUrl: (_) => null,
  );

  // 固定「今天 12:00 起」的时间窗（避免午夜跨界导致跨天分支破坏用例）
  DateTime noon(int minutes) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, 12, minutes);
  }

  testWidgets('连续两条(<5min)：第二条不显示气泡时间，第一条显示', (tester) async {
    logic.messages.addAll([_msg('s1', noon(0)), _msg('s2', noon(1))]);
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 第一条（列表最早，prev==null）保留时间
    expect(find.text('12:00'), findsOneWidget);
    // 第二条连续消息不显示时间
    expect(find.text('12:01'), findsNothing);
  });

  testWidgets('跨分割线(>5min)：只有分割线标注时间，气泡不重复（NP-07）', (tester) async {
    logic.messages.addAll([_msg('s1', noon(0)), _msg('s2', noon(10))]);
    await tester.pumpWidget(wrapBody(buildListBody()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 12:00 消息：分割线不出现（prev==null），气泡时间保留
    expect(find.text('12:00'), findsOneWidget);
    // 12:10 消息：分割线标注 12:10；气泡不再重复同一时刻（真机实锤「17:42/17:42」根因）
    expect(find.byKey(const ValueKey('msg_divider_s2')), findsOneWidget);
    expect(find.text('12:10'), findsOneWidget);
  });

  testWidgets('隐藏时间时状态行保留（已读/失败态语义），默认参数下时间仍显示', (tester) async {
    final mine = _msg('s1', noon(0), fromUserId: '1001');
    // 默认 showTimestamp=true：时间正常渲染
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: mine,
            isMe: true,
            myAvatarUrl: '',
            otherAvatarUrl: '',
          ),
        ),
      ),
    );
    expect(find.text('12:00'), findsOneWidget);

    // showTimestamp=false：时间隐藏，但已读状态（OkDelivState）仍在
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: mine,
            isMe: true,
            myAvatarUrl: '',
            otherAvatarUrl: '',
            showTimestamp: false,
          ),
        ),
      ),
    );
    expect(find.text('12:00'), findsNothing);
    expect(find.byType(OkDelivState), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
