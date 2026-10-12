import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

class MockIMSDKManager extends Mock implements IMSDKManager {}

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
    logic.conversation = groupConversation(); // chatType=2，isGroupChat=true
  });
  tearDown(() => Get.reset());

  test('A1G: 群聊发送成功 → messages 末尾消息为 serverReceived', () async {
    when(() => mockSdk.sendMessage(any())).thenAnswer((_) async => makeMessage(
        clientMsgId: 'c1',
        msgId: 's1',
        status: MessageStatus.serverReceived,
        toUserId: '9001',
        chatId: '100-2-9001'));
    await logic.sendTextMessage('hi');
    expect(logic.messages.last.status, MessageStatus.serverReceived);
  });

  test('A2G: 群聊发送失败 → fail', () async {
    when(() => mockSdk.sendMessage(any())).thenAnswer((_) async => null);
    final f = runZonedGuarded(() async {
      await logic.sendTextMessage('hi');
    }, (_, __) {});
    await f!;
    await Future.delayed(const Duration(milliseconds: 30));
    expect(logic.messages.last.status, MessageStatus.fail);
  });

  test('A3G: 群聊 retryMessage 成功', () async {
    final failed = makeMessage(
        clientMsgId: 'r1',
        status: MessageStatus.fail,
        toUserId: '9001',
        chatId: '100-2-9001');
    logic.messages.add(failed);
    when(() => mockSdk.retryMessage(any())).thenAnswer((_) async => makeMessage(
        clientMsgId: 'r1',
        msgId: 's1',
        status: MessageStatus.serverReceived,
        toUserId: '9001',
        chatId: '100-2-9001'));
    logic.retryMessage(failed);
    await Future.delayed(const Duration(milliseconds: 20));
    expect(logic.messages.last.status, MessageStatus.serverReceived);
  });

  test('A4G: 群聊 retryMessage 失败 → 仍 fail', () async {
    final failed = makeMessage(
        clientMsgId: 'r1',
        status: MessageStatus.fail,
        toUserId: '9001',
        chatId: '100-2-9001');
    logic.messages.add(failed);
    when(() => mockSdk.retryMessage(any())).thenAnswer((_) async => null);
    logic.retryMessage(failed);
    await Future.delayed(const Duration(milliseconds: 20));
    expect(logic.messages.last.status, MessageStatus.fail);
  });
}
