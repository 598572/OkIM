import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

class MockIMSDKManager extends Mock implements IMSDKManager {}

/// CH7W-006（发送端）：引用消息把昵称写入 replyToContent 前缀「昵称: 摘要」，
/// 供对端/历史消息在无昵称缓存时兜底；自己引用自己不加「我: 」前缀
/// （对端视角无意义，渲染端标题行已解析）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockIMSDKManager mockSdk;
  late ChatLogic logic;

  late ChatMessage? captured;

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');
    final appData = AppData()..user.value = testUser();
    mockSdk = MockIMSDKManager();
    logic = ChatLogic(imSdkManager: mockSdk, appData: appData);
    captured = null;
  });
  tearDown(() => Get.reset());

  void stubSend() {
    when(() => mockSdk.sendMessage(any())).thenAnswer((inv) async {
      captured = inv.positionalArguments[0] as ChatMessage;
      return captured!.copyWith(
        status: MessageStatus.serverReceived,
        msgId: 's1',
      );
    });
  }

  test('群聊引用：replyToContent 写入「昵称: 摘要」前缀', () async {
    logic.conversation = groupConversation();
    logic.groupMemberNames['9002'] = '林哥';
    logic.replyingToMessage.value =
        makeMessage(fromUserId: '9002', toUserId: '9001', chatId: '100-2-9001');
    stubSend();
    await logic.sendReplyMessage('收到');
    expect(captured, isNotNull);
    expect(captured!.replyToContent, '林哥: hi');
  });

  test('单聊引用：前缀为对端昵称', () async {
    logic.conversation = c2cConversation().copyWith(targetUserName: '小红');
    logic.replyingToMessage.value = makeMessage(
      fromUserId: '1002',
      toUserId: '1001',
      chatId: '100-1-1001-1002',
    );
    stubSend();
    await logic.sendReplyMessage('收到');
    expect(captured!.replyToContent, '小红: hi');
  });

  test('自己引用自己：不加「我: 」前缀', () async {
    logic.conversation = groupConversation();
    // makeMessage 默认 fromUserId '1001' == currentUserId
    logic.replyingToMessage.value =
        makeMessage(toUserId: '9001', chatId: '100-2-9001');
    stubSend();
    await logic.sendReplyMessage('收到');
    expect(captured!.replyToContent, 'hi');
  });

  test('引用长摘要按 50 字符截断不切半 emoji', () async {
    logic.conversation = groupConversation();
    logic.groupMemberNames['9002'] = '林哥';
    final longContent = '😀' * 60;
    logic.replyingToMessage.value = ChatMessage(
      clientMsgId: 'c2',
      msgId: '',
      content: longContent,
      fromUserId: '9002',
      toUserId: '9001',
      type: 1,
      status: MessageStatus.sending,
      timestamp: DateTime.now(),
      chatId: '100-2-9001',
    );
    stubSend();
    await logic.sendReplyMessage('收到');
    final prefix = '林哥: ';
    expect(captured!.replyToContent!.startsWith(prefix), isTrue);
    final body = captured!.replyToContent!.substring(prefix.length);
    // 截断后是完整 emoji + 省略号，无半个字符
    expect(body.endsWith('...'), isTrue);
    expect(body.contains('�'), isFalse);
  });
}
