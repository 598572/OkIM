import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

/// PP-072：聊天页清空记录是**假成功**。
///
/// 视图原先 `controller.clearChatRecords()` **不 await** 就弹「聊天记录已清空」；
/// 而控制器内部失败时会再弹一条「本机已清空；云端记录清理失败」——
/// 两条互相矛盾的提示并存。
/// （群信息页入口已是正确形态：控制器返回 bool、视图 await 后按真实结果反馈。）
class _MockIMSDKManager extends Mock implements IMSDKManager {
  @override
  InternalFinalCallback<void> get onStart =>
      InternalFinalCallback<void>(callback: () {});

  @override
  InternalFinalCallback<void> get onDelete =>
      InternalFinalCallback<void>(callback: () {});
}

Conversation _convWithoutChatId() => Conversation(
  name: '',
  headImage: '',
  lastMessage: '',
  timestamp: '',
  userId: '1001',
  unreadCount: 0,
  targetUserId: '1002',
  chatId: null,
  chatType: 1,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _MockIMSDKManager mockSdk;

  setUp(() {
    Get.testMode = true;
    Get.put(AppData()..user.value = testUser());
    mockSdk = _MockIMSDKManager();
    Get.put<IMSDKManager>(mockSdk);
  });
  tearDown(() => Get.reset());

  testWidgets('会话无 chatId → 清空返回 false 且提示失败（不再静默当成功）', (tester) async {
    final logic = ChatLogic(imSdkManager: mockSdk);
    logic.conversation = _convWithoutChatId();

    await tester.pumpWidget(
      const GetMaterialApp(home: Scaffold(body: SizedBox())),
    );

    final serverOk = await logic.clearChatRecords();
    await tester.pump();

    expect(
      serverOk,
      isFalse,
      reason: 'PP-072：没有 chatId 就清不了服务端水位，不能返回成功让视图弹「已清空」',
    );
    expect(
      find.text('本机已清空；云端记录清理失败，稍后可重试'),
      findsOneWidget,
      reason: '失败要有提示，供用户重试',
    );
    expect(tester.takeException(), isNull);
  });
}
