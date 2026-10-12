import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/realtime_read_policy.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

class MockIMSDKManager extends Mock implements IMSDKManager {}

/// fix-c2c-read-flaky：
/// 1) 实时已读上报决策（H4）：停留单聊页收到对方新消息也立即上报已读水位线，
///    不再只有群聊有（修复前 `if (isGroupChat && ...)`，单聊必须重进才补报 → 「必须重进才能看到已读」）。
/// 2) 重进会话增量游标（H3）：本地 50 条 DESC（最新在前），游标必须取最新条，
///    修复前取 localMessages.last（最旧）→ 每次重进都重拉约 49 条旧消息。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockIMSDKManager mockSdk;
  late ChatLogic logic;

  const c2cChatId = '100-1-1001-1002';

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');

    final appData = AppData()..user.value = testUser();
    mockSdk = MockIMSDKManager();
    logic = ChatLogic(imSdkManager: mockSdk, appData: appData);
    logic.conversation = c2cConversation();
    // _debugChatInfo 访问 SDK isInitialized，mocktail 未打桩返回 null → bool 强转崩
    when(() => mockSdk.isInitialized).thenReturn(true);
  });
  tearDown(() => Get.reset());

  group('shouldReportRealtimeRead（H4 实时已读决策）', () {
    test('单聊收到对方新消息且带服务端 msgId → 应实时上报（与群聊同规则）', () {
      expect(
        shouldReportRealtimeRead(
          messageFromUserId: '1002',
          currentUserId: '1001',
          messageMsgId: '6001',
        ),
        isTrue,
        reason: '修复前该条件被 isGroupChat 圈死，单聊恒不上报',
      );
    });

    test('群聊同样触发', () {
      expect(
        shouldReportRealtimeRead(
          messageFromUserId: '1003',
          currentUserId: '1001',
          messageMsgId: '7001',
        ),
        isTrue,
      );
    });

    test('本人消息不回显上报', () {
      expect(
        shouldReportRealtimeRead(
          messageFromUserId: '1001',
          currentUserId: '1001',
          messageMsgId: '6001',
        ),
        isFalse,
      );
    });

    test('尚无服务端 msgId（发送中/本地临时）不上报', () {
      expect(
        shouldReportRealtimeRead(
          messageFromUserId: '1002',
          currentUserId: '1001',
          messageMsgId: '',
        ),
        isFalse,
      );
    });

    test('走查12项#8回归：系统提示（fromUserId=0/空）不作已读锚点', () {
      // 「全员禁言已开启/关闭」等群管理提示仅存客户端本地（服务端无记录），
      // msgId 是客户端批次雪花 id——一旦上报会虚高水位线，永久误判他人后续
      // 消息为已读（不同 worker 雪花 id 不保序）。
      expect(
        shouldReportRealtimeRead(
          messageFromUserId: '0',
          currentUserId: '1001',
          messageMsgId: '2108379353525129221',
        ),
        isFalse,
      );
      expect(
        shouldReportRealtimeRead(
          messageFromUserId: '',
          currentUserId: '1001',
          messageMsgId: '2108379353525129221',
        ),
        isFalse,
      );
      expect(isSystemTipSender('0'), isTrue);
      expect(isSystemTipSender(''), isTrue);
      expect(isSystemTipSender('1002'), isFalse);
    });
  });

  group('重进会话增量游标（H3）', () {
    test('本地 DESC 列表：游标取最新 msgId，不重拉旧消息', () async {
      // 本地 50 条 DESC：newest 在前（getLatestMessagesByChatId 固定 timestamp DESC, id DESC）
      final local = [
        makeMessage(
          clientMsgId: 'c50',
          msgId: '50',
          status: MessageStatus.readed,
          chatId: c2cChatId,
        ).copyWith(timestamp: DateTime(2026, 8, 19, 12, 0, 50)),
        makeMessage(
          clientMsgId: 'c49',
          msgId: '49',
          status: MessageStatus.readed,
          chatId: c2cChatId,
        ).copyWith(timestamp: DateTime(2026, 8, 19, 12, 0, 49)),
        makeMessage(
          clientMsgId: 'c48',
          msgId: '48',
          status: MessageStatus.readed,
          chatId: c2cChatId,
        ).copyWith(timestamp: DateTime(2026, 8, 19, 12, 0, 48)),
      ];
      when(() => mockSdk.getLatestMessagesByChatId(c2cChatId, limit: 50))
          .thenAnswer((_) async => local);
      when(() => mockSdk.fetchC2CHistory(
            chatId: c2cChatId,
            lastMsgId: any(named: 'lastMsgId'),
            pageSize: 50,
            reverse: false,
          )).thenAnswer((_) async => []);
      when(() => mockSdk.sendReadReceipt(any(), any(), chatType: any(named: 'chatType')))
          .thenReturn(null);

      await logic.initMessagesAndSync();

      // 游标必须是本地最新条 '50'，而非最旧条 '48'（修复前 localMessages.last → '48'）
      verify(() => mockSdk.fetchC2CHistory(
            chatId: c2cChatId,
            lastMsgId: '50',
            pageSize: 50,
            reverse: false,
          )).called(1);
    });

    test('最新条 msgId 为空（发送未回填）：跳过取最新非空，不传空串', () async {
      // 本地 DESC：最新条是发送中（msgId 空），第二条有 msgId
      final local = [
        makeMessage(
          clientMsgId: 'c51',
          msgId: '',
          status: MessageStatus.sending,
          chatId: c2cChatId,
        ).copyWith(timestamp: DateTime(2026, 8, 19, 12, 0, 51)),
        makeMessage(
          clientMsgId: 'c50',
          msgId: '50',
          status: MessageStatus.readed,
          chatId: c2cChatId,
        ).copyWith(timestamp: DateTime(2026, 8, 19, 12, 0, 50)),
        makeMessage(
          clientMsgId: 'c48',
          msgId: '48',
          status: MessageStatus.readed,
          chatId: c2cChatId,
        ).copyWith(timestamp: DateTime(2026, 8, 19, 12, 0, 48)),
      ];
      when(() => mockSdk.getLatestMessagesByChatId(c2cChatId, limit: 50))
          .thenAnswer((_) async => local);
      when(() => mockSdk.fetchC2CHistory(
            chatId: c2cChatId,
            lastMsgId: any(named: 'lastMsgId'),
            pageSize: 50,
            reverse: false,
          )).thenAnswer((_) async => []);
      when(() => mockSdk.sendReadReceipt(any(), any(), chatType: any(named: 'chatType')))
          .thenReturn(null);

      await logic.initMessagesAndSync();

      // 空串会被服务端当无游标 + reverse:false 拉最旧一页 → 必须跳过空 msgId 取 '50'
      verifyNever(() => mockSdk.fetchC2CHistory(
            chatId: c2cChatId,
            lastMsgId: '',
            pageSize: 50,
            reverse: false,
          ));
      verify(() => mockSdk.fetchC2CHistory(
            chatId: c2cChatId,
            lastMsgId: '50',
            pageSize: 50,
            reverse: false,
          )).called(1);
    });

    test('无本地消息：游标为 null 走全量最新页', () async {
      when(() => mockSdk.getLatestMessagesByChatId(c2cChatId, limit: 50))
          .thenAnswer((_) async => []);
      when(() => mockSdk.fetchC2CHistory(
            chatId: c2cChatId,
            lastMsgId: null,
            pageSize: 50,
            reverse: false,
          )).thenAnswer((_) async => []);
      when(() => mockSdk.sendReadReceipt(any(), any(), chatType: any(named: 'chatType')))
          .thenReturn(null);

      await logic.initMessagesAndSync();

      verify(() => mockSdk.fetchC2CHistory(
            chatId: c2cChatId,
            lastMsgId: null,
            pageSize: 50,
            reverse: false,
          )).called(1);
    });
  });
}
