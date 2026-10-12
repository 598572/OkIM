import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

class MockIMSDKManager extends Mock implements IMSDKManager {}

/// feat-group-read-count-refresh：进群增量加载 + 群已读增量刷新。
/// 对应 spec「进群增量加载群消息」「已读回执触发增量刷新」——
/// 本地有消息时只增量拉新 + 增量查询对齐 readCount，不再全量拉最新页。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockIMSDKManager mockSdk;
  late ChatLogic logic;

  const groupChatId = '100-2-9001';

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');

    final appData = AppData()..user.value = testUser();
    mockSdk = MockIMSDKManager();
    logic = ChatLogic(imSdkManager: mockSdk, appData: appData);
    logic.conversation = groupConversation();
  });
  tearDown(() => Get.reset());

  test('4.1 本地有消息进群：只增量拉新 + 已读对齐，不全量重拉', () async {
    final local = [
      makeMessage(
        clientMsgId: 'c50',
        msgId: '50',
        status: MessageStatus.readed,
        chatId: groupChatId,
        readCount: 5,
      ),
    ];
    when(() => mockSdk.getLatestMessagesByChatId(groupChatId, limit: 50))
        .thenAnswer((_) async => local);
    when(() => mockSdk.fetchGroupHistory(
          chatId: groupChatId,
          lastMsgId: '50',
          pageSize: 50,
          reverse: false,
        )).thenAnswer((_) async => [
      makeMessage(
        clientMsgId: 'c51',
        msgId: '51',
        status: MessageStatus.readed,
        chatId: groupChatId,
        readCount: 2,
      ),
    ]);
    when(() => mockSdk.fetchGroupReadCounts(
          chatId: groupChatId,
          fromMsgId: '50',
          toMsgId: '50',
        )).thenAnswer((_) async => [
      {'msgId': '50', 'readCount': 5},
    ]);
    when(() => mockSdk.sendReadReceipt(any(), any(), chatType: any(named: 'chatType')))
        .thenReturn(null);

    await logic.initMessagesAndSync();

    // 增量拉新：游标 = 本地最后 msgId，reverse=false，绝不传 null 全量
    verify(() => mockSdk.fetchGroupHistory(
          chatId: groupChatId,
          lastMsgId: '50',
          pageSize: 50,
          reverse: false,
        )).called(1);
    // 已读对齐：增量查询接口被调，区间覆盖当前列表（本地消息；新消息 readCount 由增量历史自带）
    verify(() => mockSdk.fetchGroupReadCounts(
          chatId: groupChatId,
          fromMsgId: '50',
          toMsgId: '50',
        )).called(1);

    // 新消息合并进列表且带 readCount（来自增量历史）；本地消息 readCount 对齐为 5
    expect(logic.messages.map((m) => m.msgId), containsAll(['50', '51']));
    expect(logic.messages.firstWhere((m) => m.msgId == '50').readCount, 5);
    expect(logic.messages.firstWhere((m) => m.msgId == '51').readCount, 2);
  });

  test('4.1b 本地无消息进群：才全量拉最新页一次', () async {
    when(() => mockSdk.getLatestMessagesByChatId(groupChatId, limit: 50))
        .thenAnswer((_) async => []);
    when(() => mockSdk.fetchGroupHistory(
          chatId: groupChatId,
          lastMsgId: any(named: 'lastMsgId'),
          pageSize: 50,
          reverse: any(named: 'reverse'),
        )).thenAnswer((_) async => [
      makeMessage(
        clientMsgId: 'c1',
        msgId: '1',
        status: MessageStatus.readed,
        chatId: groupChatId,
        readCount: 0,
      ),
    ]);
    when(() => mockSdk.sendReadReceipt(any(), any(), chatType: any(named: 'chatType')))
        .thenReturn(null);

    await logic.initMessagesAndSync();

    // 全量：lastMsgId=null 且 reverse=true（reverse 由 lastMsgId==null 决定）
    verify(() => mockSdk.fetchGroupHistory(
          chatId: groupChatId,
          lastMsgId: null,
          pageSize: 50,
          reverse: true,
        )).called(1);
    expect(logic.messages.single.msgId, '1');
  });

  test('4.2 已读增量查询只更新 readCount，不触发历史全量拉取', () async {
    final local = [
      makeMessage(
        clientMsgId: 'c50',
        msgId: '50',
        status: MessageStatus.readed,
        chatId: groupChatId,
        readCount: 1,
      ),
    ];
    when(() => mockSdk.getLatestMessagesByChatId(groupChatId, limit: 50))
        .thenAnswer((_) async => local);
    when(() => mockSdk.fetchGroupHistory(
          chatId: groupChatId,
          lastMsgId: '50',
          pageSize: 50,
          reverse: false,
        )).thenAnswer((_) async => []);
    when(() => mockSdk.fetchGroupReadCounts(
          chatId: groupChatId,
          fromMsgId: '50',
          toMsgId: '50',
        )).thenAnswer((_) async => [
      {'msgId': '50', 'readCount': 7},
    ]);
    when(() => mockSdk.sendReadReceipt(any(), any(), chatType: any(named: 'chatType')))
        .thenReturn(null);

    await logic.initMessagesAndSync();

    // 已读对齐把 50 的 readCount 从 1 更新到 7（局部更新，不整表重建）
    expect(logic.messages.single.readCount, 7);
    // 全程未出现全量最新页请求（lastMsgId=null 的历史请求只允许 4.1b 场景）
    verifyNever(() => mockSdk.fetchGroupHistory(
          chatId: groupChatId,
          lastMsgId: null,
          pageSize: 50,
          reverse: true,
        ));
  });
}
