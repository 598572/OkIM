import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

/// PP-092：从搜索 / 收藏 / 群成员进聊天页时，会话是**手拼的 Conversation**，
/// `chatId` 是**空串**（不是 null）——同一文件里 5 处同类守护都写成
/// `chatId == null || chatId.isEmpty`（PP-072 的注释直接点明「搜索/收藏等入口进来的会话」），
/// 只有置顶/免打扰这两处漏判 `isEmpty`：
/// 空串照样翻本地态 → 视图无条件弹「已置顶 / 已开启免打扰」→ **假成功**
/// （SDK 的 pinConversation('') 什么也没存下，退出重进就还原）。
class MockIMSDKManager extends Mock implements IMSDKManager {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockIMSDKManager mockSdk;
  late ChatLogic logic;

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');

    mockSdk = MockIMSDKManager();
    logic = ChatLogic(imSdkManager: mockSdk, appData: AppData()..user.value = testUser());
  });
  tearDown(() => Get.reset());

  /// 搜索/收藏入口的手拼会话：chatId 为空串
  Conversation emptyChatIdConversation() => Conversation(
    name: '',
    headImage: '',
    lastMessage: '',
    timestamp: '',
    userId: '1001',
    unreadCount: 0,
    targetUserId: '1002',
    chatId: '',
    chatType: 1,
  );

  group('PP-092 置顶/免打扰：chatId 为空串时不得假成功', () {
    test('空 chatId 置顶 → 不翻本地态、不写 SDK、返回 false', () {
      logic.conversation = emptyChatIdConversation();

      final ok = logic.toggleChatPin();

      expect(ok, isFalse, reason: 'PP-092：调用方要据此决定弹什么 toast，不能假装成功');
      expect(
        logic.isChatPinned.value,
        isFalse,
        reason: 'PP-092：本地态翻了就会显示「已置顶」，但服务端/SDK 根本没存',
      );
      verifyNever(() => mockSdk.pinConversation(any(), any()));
    });

    test('空 chatId 免打扰 → 同上', () {
      logic.conversation = emptyChatIdConversation();

      final ok = logic.toggleChatMute();

      expect(ok, isFalse);
      expect(logic.isChatMuted.value, isFalse);
      verifyNever(() => mockSdk.muteConversation(any(), any()));
    });

    test('chatId 正常时照旧生效（守卫不得误伤）', () {
      logic.conversation = c2cConversation();
      when(() => mockSdk.pinConversation(any(), any()))
          .thenAnswer((_) async {});
      when(() => mockSdk.muteConversation(any(), any()))
          .thenAnswer((_) async {});

      expect(logic.toggleChatPin(), isTrue);
      expect(logic.isChatPinned.value, isTrue);
      expect(logic.toggleChatMute(), isTrue);
      expect(logic.isChatMuted.value, isTrue);
    });
  });
}
