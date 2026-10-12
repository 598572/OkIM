import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

class MockIMSDKManager extends Mock implements IMSDKManager {}

/// ch7 问题3：收藏/搜索跳转「有时不居中」——本地未命中时不再循环翻 20 页，
/// 改为以目标 msgId 为锚向服务端拉前后各一页（reverse=true/false）合并定位；
/// 仍找不到 toast「原消息可能已删除」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ChatLogic logic;
  late MockIMSDKManager mockSdk;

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

  ChatMessage msg(String id, int minute) => makeMessage(
        clientMsgId: 'c$id',
        msgId: id,
      ).copyWith(timestamp: DateTime(2026, 8, 20, 10, minute));

  Future<void> pumpHost(WidgetTester tester) async {
    await tester.pumpWidget(
      GetMaterialApp(home: Scaffold(body: Container())),
    );
  }

  testWidgets('本地未命中：以目标为锚拉前后各一页，锚点消息并入列表并高亮',
      (tester) async {
    await pumpHost(tester);
    // 本地只有更新的一页
    logic.messages.assignAll([msg('90', 50), msg('91', 51)]);
    // 锚点前页（更旧，includeAnchor=true 把锚点本体带回）与锚点后页（更新，
    // 不重复请求锚点）都不含锚点本身之外的重复消息
    when(() => mockSdk.fetchC2CHistory(
          chatId: '100-1-1001-1002',
          lastMsgId: '42',
          pageSize: 50,
          reverse: true,
          includeAnchor: true,
        )).thenAnswer((_) async => [msg('40', 10), msg('41', 11)]);
    when(() => mockSdk.fetchC2CHistory(
          chatId: '100-1-1001-1002',
          lastMsgId: '42',
          pageSize: 50,
          reverse: false,
          includeAnchor: false,
        )).thenAnswer((_) async => []);

    final anchor = msg('42', 42);
    await logic.jumpToMessage('42', anchorMessage: anchor);
    await tester.pump();

    // 锚点拉取：两个方向各一次；单聊与群聊同构，older 页必须带 includeAnchor=true
    verify(() => mockSdk.fetchC2CHistory(
          chatId: '100-1-1001-1002',
          lastMsgId: '42',
          pageSize: 50,
          reverse: true,
          includeAnchor: true,
        )).called(1);
    verify(() => mockSdk.fetchC2CHistory(
          chatId: '100-1-1001-1002',
          lastMsgId: '42',
          pageSize: 50,
          reverse: false,
          includeAnchor: false,
        )).called(1);
    // 不再走循环翻页
    verifyNever(() => mockSdk.fetchC2CHistory(
          chatId: '100-1-1001-1002',
          lastMsgId: '90',
          pageSize: 50,
        ));
    // 锚点 + 前页都并入了列表（reverse 列表 0 为最新）
    expect(logic.messages.map((m) => m.msgId), containsAll(['40', '41', '42', '90', '91']));
    expect(logic.highlightedMsgId.value, '42');
    // 等 3s 高亮清除 Timer 结束，避免「Timer is still pending」
    await tester.pump(const Duration(seconds: 7)); // 高亮清除定时器已延至 6s（E-UX）
    expect(tester.takeException(), isNull);
  });

  testWidgets('锚点拉取为空且无副本：toast 原消息可能已删除', (tester) async {
    await pumpHost(tester);
    logic.messages.assignAll([msg('90', 50)]);
    when(() => mockSdk.fetchC2CHistory(
          chatId: any(named: 'chatId'),
          lastMsgId: any(named: 'lastMsgId'),
          pageSize: any(named: 'pageSize'),
          reverse: any(named: 'reverse'),
          includeAnchor: any(named: 'includeAnchor'),
        )).thenAnswer((_) async => []);

    await logic.jumpToMessage('42');
    await tester.pump(const Duration(seconds: 7)); // 高亮清除定时器已延至 6s（E-UX）

    expect(logic.highlightedMsgId.value, '');
    // Get.snackbar 提示（Get.testMode 不渲染真 UI，断言不抛异常 + 未高亮）
    expect(tester.takeException(), isNull);
  });

  testWidgets('本地命中：不触发锚点拉取', (tester) async {
    await pumpHost(tester);
    logic.messages.assignAll([msg('42', 42)]);
    await logic.jumpToMessage('42');
    await tester.pump();

    expect(logic.highlightedMsgId.value, '42');
    verifyNever(() => mockSdk.fetchC2CHistory(
          chatId: any(named: 'chatId'),
          lastMsgId: any(named: 'lastMsgId'),
          pageSize: any(named: 'pageSize'),
          reverse: any(named: 'reverse'),
          includeAnchor: any(named: 'includeAnchor'),
        ));
    await tester.pump(const Duration(seconds: 7)); // 高亮清除定时器已延至 6s（E-UX）
    expect(tester.takeException(), isNull);
  });
}
