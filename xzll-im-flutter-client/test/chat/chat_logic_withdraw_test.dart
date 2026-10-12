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

/// 群撤回客户端层（ChatLogic）测试（fix-group-withdraw-redo）。
///
/// - C1：群消息撤回 → 路由到 withdrawGroupMessage（spec Req1「群内发送方撤回消息」）
/// - C2：撤回在途时再次撤回 → 单飞阻断（design 决策5，非 spec）
/// - C3：msgId 为空 → 拦截不发包（spec Req1「空值请求在客户端被拦截」）
///
/// _withdrawGroupMessage happy path 会调 Get.snackbar('撤回中')，纯单测无 overlay 时
/// 其 async error 会泄漏到测试 zone。沿用 chat_logic_group_test A2G 的既定模式：用
/// runZonedGuarded 吞掉该 async error——sdk 调用在 snackbar 之前已同步完成，verify 仍成立。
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

  test('C1: 群消息撤回 → 路由到 withdrawGroupMessage（spec 群内发送方撤回消息）', () async {
    final msg = makeMessage(
      msgId: '5001',
      chatId: '100-2-9001',
      toUserId: '9001',
      status: MessageStatus.serverReceived,
    );
    final f = runZonedGuarded(() async {
      await logic.withdrawMessage(msg);
    }, (_, __) {});
    await f!;
    await Future.delayed(const Duration(milliseconds: 30));
    verify(() => mockSdk.withdrawGroupMessage(any(), '5001')).called(1);
  });

  test('C2: 撤回在途时再次撤回 → 单飞阻断，withdrawGroupMessage 只调一次（design 决策5）', () async {
    final msg = makeMessage(
      msgId: '5001',
      chatId: '100-2-9001',
      toUserId: '9001',
      status: MessageStatus.serverReceived,
    );
    final f = runZonedGuarded(() async {
      await logic.withdrawMessage(msg); // 第一次：进入"撤回中"态
      await logic.withdrawMessage(msg); // 第二次：应被 _withdrawingGroupMsgIds 阻断
    }, (_, __) {});
    await f!;
    await Future.delayed(const Duration(milliseconds: 30));
    verify(() => mockSdk.withdrawGroupMessage(any(), '5001')).called(1);
  });

  test('C3: msgId 为空 → 拦截，不调 withdrawGroupMessage（spec 空值请求在客户端被拦截）', () async {
    final msg = makeMessage(
      msgId: '', // 服务端 msgId 尚未回填
      chatId: '100-2-9001',
      toUserId: '9001',
      status: MessageStatus.serverReceived,
    );
    await logic.withdrawMessage(msg);
    verifyNever(() => mockSdk.withdrawGroupMessage(any(), any()));
  });
}
