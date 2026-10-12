import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/local_conversation_mapper.dart';
import 'package:xzll_im_flutter_client/services/conversation_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../helpers/fake_imsdk_manager.dart';

/// 服务端会话数据源替身：可模拟成功/失败。
class _StubSource implements ConversationListSource {
  _StubSource({this.fail = false, this.rows = const []});

  bool fail;
  List<Conversation> rows;
  int calls = 0;

  @override
  Future<ApiResponse<List<Conversation>>> getConversationList({
    int currentPage = 1,
    int pageSize = 20,
  }) async {
    calls++;
    if (fail) {
      return ApiResponse<List<Conversation>>(
        code: -1,
        message: '服务器错误(503): Service Unavailable',
      );
    }
    return ApiResponse<List<Conversation>>(code: 1, data: rows);
  }
}

Conversation _localConv(String id) => Conversation(
  name: '',
  headImage: '',
  lastMessage: '本地消息$id',
  timestamp: '1758000000000',
  userId: 'me',
  unreadCount: 1,
  chatId: 'chat-$id',
  targetUserId: 'u$id',
);

/// PP-139：会话列表首屏从未使用本地数据。
///
/// SDK 早已提供公开方法 `XZLLIMClient.getConversations()`（读本地 `conversations` 表，
/// 见 `xzll_database_manager.dart:1127`），但客户端 `IMSDKManager` 里零调用 ——
/// 后果：服务端不可用时（如一次后端重启）用户**完全看不到历史会话**。
/// 本组用例钉住「本地行 → Conversation」的映射契约。
void main() {
  group('localRowToConversation（纯函数）', () {
    test('单聊：字段映射正确（chatId/未读/时间/最后一条）', () {
      final c = localRowToConversation({
        'chatId': 'c2c_100_200',
        'targetUserId': '200',
        'chatType': 1,
        'lastMessage': '在吗',
        'lastMsgId': 'm1',
        'lastMsgTime': 1758000000000,
        'lastMsgFormat': 1,
        'unreadCount': 3,
        'atMe': 0,
      }, currentUserId: '100');

      expect(c, isNotNull);
      expect(c!.chatId, 'c2c_100_200');
      expect(c.targetUserId, '200');
      expect(c.lastMessage, '在吗');
      expect(c.unreadCount, 3);
      expect(c.timestamp, '1758000000000', reason: '展示层只认毫秒串');
      expect(c.atMeFlag, isFalse);
    });

    test('群聊：带群名与群 id', () {
      final c = localRowToConversation({
        'chatId': 'group_9',
        'targetUserId': '9',
        'chatType': 2,
        'groupId': '9',
        'groupName': '测试群聊008',
        'lastMessage': '哈哈',
        'lastMsgTime': 1758000000001,
        'unreadCount': 0,
      }, currentUserId: '100');

      expect(c!.chatType, 2);
      expect(c.groupId, '9');
      expect(c.groupName, '测试群聊008');
      expect(c.name, '测试群聊008', reason: '群名可直接作为展示名兜底');
    });

    test('atMe=1 → atMeFlag 为 true（[有人@我] 不因走本地而丢）', () {
      final c = localRowToConversation({
        'chatId': 'group_9',
        'targetUserId': '9',
        'chatType': 2,
        'atMe': 1,
        'lastMsgTime': 1758000000002,
      }, currentUserId: '100');

      expect(c!.atMeFlag, isTrue);
    });

    test('缺 chatId → 返回 null（脏行不污染列表）', () {
      expect(
        localRowToConversation({'targetUserId': '1'}, currentUserId: '100'),
        isNull,
      );
      expect(
        localRowToConversation({'chatId': ''}, currentUserId: '100'),
        isNull,
      );
    });

    test('lastMsgTime 缺失/非法 → 不抛异常，时间留空', () {
      final c = localRowToConversation({
        'chatId': 'c1',
        'targetUserId': '1',
        'lastMsgTime': null,
      }, currentUserId: '100');
      expect(c, isNotNull);
      expect(c!.timestamp, anyOf(isNull, isEmpty));
    });
  });

  group('ConversationLogic 首屏本地兜底', () {
    setUp(() {
      Get.testMode = true;
    });
    tearDown(() => Get.reset());

    test('服务端不可用（503）→ 仍显示本地会话，且不被清空', () async {
      final fake = FakeIMSDKManager()
        ..localConversations = [_localConv('1'), _localConv('2')];
      Get.put<IMSDKManager>(fake);
      final source = _StubSource(fail: true);
      final logic = ConversationLogic(conversationService: source);

      await logic.loadConversations();

      expect(
        logic.conversationList.length,
        2,
        reason: 'PP-139：接口挂掉时用户仍应看到本地会话（这次后端重启就是此场景）',
      );
      expect(logic.errorMessage.value, isNotEmpty, reason: '仍要记录失败，便于上层提示');
    });

    test('服务端可用 → 本地先渲染，回源后以服务端数据为准', () async {
      final fake = FakeIMSDKManager()..localConversations = [_localConv('1')];
      Get.put<IMSDKManager>(fake);
      final source = _StubSource(
        rows: [_localConv('1'), _localConv('2'), _localConv('3')],
      );
      final logic = ConversationLogic(conversationService: source);

      await logic.loadConversations();

      expect(source.calls, 1, reason: '仍要回源');
      expect(
        logic.conversationList.length,
        3,
        reason: '本地 1 条 + 服务端 3 条合并后应为服务端的 3 条',
      );
    });

    test('本地为空 → 不干扰网络路径（退化为原行为）', () async {
      Get.put<IMSDKManager>(FakeIMSDKManager());
      final source = _StubSource(rows: [_localConv('1')]);
      final logic = ConversationLogic(conversationService: source);

      await logic.loadConversations();

      expect(logic.conversationList.length, 1);
      expect(source.calls, 1);
    });
  });
}
