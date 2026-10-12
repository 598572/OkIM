import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

// 必须用 mocktail 的 implements Mock：IMSDKManager 构造时 eager 实例化真实 SDK，
// extends 会触发它并在纯 Dart 测试崩溃；Mock 的 noSuchMethod 跳过真实构造。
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
    logic.conversation = c2cConversation();
  });
  tearDown(() => Get.reset());

  test('A1: 单聊发送成功 → messages 末尾消息为 serverReceived', () async {
    when(() => mockSdk.sendMessage(any())).thenAnswer((_) async => makeMessage(
        clientMsgId: 'c1', msgId: 's1', status: MessageStatus.serverReceived));
    await logic.sendTextMessage('hi');
    expect(logic.messages.last.status, MessageStatus.serverReceived);
  });

  test('A2: 单聊发送失败（SDK 返回 null）→ 消息标记 fail', () async {
    when(() => mockSdk.sendMessage(any())).thenAnswer((_) async => null);
    // 失败分支调 Get.snackbar，在无 GetMaterialApp 的纯 Dart 测试里异步抛 Null check；
    // messages 在 snackbar 前已标记 fail，用 runZonedGuarded 隔离该异步错误。
    final f = runZonedGuarded(() async {
      await logic.sendTextMessage('hi');
    }, (_, __) {});
    await f!;
    await Future.delayed(const Duration(milliseconds: 30));
    expect(logic.messages.last.status, MessageStatus.fail);
  });

  test('A3: retryMessage 成功 → fail 消息变为 serverReceived', () async {
    final failed = makeMessage(clientMsgId: 'r1', status: MessageStatus.fail);
    logic.messages.add(failed);
    when(() => mockSdk.retryMessage(any())).thenAnswer((_) async => makeMessage(
        clientMsgId: 'r1', msgId: 's1', status: MessageStatus.serverReceived));
    logic.retryMessage(failed); // void，内部 .then 异步
    await Future.delayed(const Duration(milliseconds: 20));
    expect(logic.messages.last.status, MessageStatus.serverReceived);
  });

  test('A4: retryMessage 失败（SDK 返回 null）→ 仍 fail', () async {
    final failed = makeMessage(clientMsgId: 'r1', status: MessageStatus.fail);
    logic.messages.add(failed);
    when(() => mockSdk.retryMessage(any())).thenAnswer((_) async => null);
    logic.retryMessage(failed);
    await Future.delayed(const Duration(milliseconds: 20));
    expect(logic.messages.last.status, MessageStatus.fail);
  });
}
