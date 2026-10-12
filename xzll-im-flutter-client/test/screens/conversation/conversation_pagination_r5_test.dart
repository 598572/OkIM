import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/services/conversation_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../helpers/fake_imsdk_manager.dart';

/// PP-067：会话列表此前只取服务端第 1 页 20 条且无触底加载，
/// 会话数 >20 的用户冷启动后看不到也打不开更早的会话。
/// 同仓 SDK `_fetchAllConversations` 已证明该接口支持分页。
class _FakeConversationService implements ConversationListSource {
  _FakeConversationService(this.pageBuilder);

  final List<Conversation> Function(int currentPage, int pageSize) pageBuilder;
  final List<int> requestedPages = [];

  @override
  Future<ApiResponse<List<Conversation>>> getConversationList({
    int currentPage = 1,
    int pageSize = 20,
  }) async {
    requestedPages.add(currentPage);
    final list = pageBuilder(currentPage, pageSize);
    return ApiResponse<List<Conversation>>(code: 1, data: list);
  }
}

Conversation _conv(String id) => Conversation(
      name: '会话$id',
      headImage: '',
      lastMessage: '内容$id',
      timestamp: '${1000000 + int.parse(id)}',
      userId: 'me',
      unreadCount: 0,
      chatId: 'chat-$id',
      targetUserId: 'u$id',
      targetUserName: '用户$id',
    );

void main() {
  setUp(() {
    Get.testMode = true;
    Get.put<IMSDKManager>(FakeIMSDKManager());
  });

  tearDown(() => Get.reset());

  group('hasMoreFromPage（纯函数）', () {
    test('返回整页 → 可能还有下一页', () {
      expect(hasMoreFromPage(20, 20), isTrue);
    });

    test('不足整页 → 已到底', () {
      expect(hasMoreFromPage(19, 20), isFalse);
    });

    test('空页 → 已到底', () {
      expect(hasMoreFromPage(0, 20), isFalse);
    });

    test('服务端多给（>pageSize）→ 仍认为可能还有', () {
      expect(hasMoreFromPage(25, 20), isTrue);
    });

    test('pageSize 非法 → 不翻页（防御）', () {
      expect(hasMoreFromPage(20, 0), isFalse);
    });
  });

  group('ConversationLogic 分页行为', () {
    test('首屏满页 → hasMore=true，触底后请求第 2 页', () async {
      final service = _FakeConversationService((page, size) {
        if (page == 1) {
          return List.generate(size, (i) => _conv('${100 + i}'));
        }
        return List.generate(5, (i) => _conv('${200 + i}'));
      });
      final logic = ConversationLogic(conversationService: service);

      await logic.loadConversations();
      expect(logic.currentPage.value, 1);
      expect(logic.hasMore.value, isTrue, reason: '满页首屏应允许继续翻页');

      await logic.loadMoreConversations();

      expect(service.requestedPages, [1, 2]);
      expect(logic.currentPage.value, 2);
      expect(
        logic.hasMore.value,
        isFalse,
        reason: '第 2 页不足整页 → 已到底',
      );
      expect(logic.conversationList.length, 25, reason: '应追加而非整表替换');
    });

    test('第 2 页为空 → hasMore=false，且不再重复请求', () async {
      final service = _FakeConversationService((page, size) {
        if (page == 1) return List.generate(size, (i) => _conv('${100 + i}'));
        return [];
      });
      final logic = ConversationLogic(conversationService: service);

      await logic.loadConversations();
      await logic.loadMoreConversations();
      await logic.loadMoreConversations();

      expect(logic.hasMore.value, isFalse);
      expect(
        service.requestedPages,
        [1, 2],
        reason: '到底之后不得再触底请求（避免无限翻页）',
      );
    });

    test('hasMore=false 时 loadMore 不发请求', () async {
      final service = _FakeConversationService(
        (page, size) => List.generate(3, (i) => _conv('${300 + i}')),
      );
      final logic = ConversationLogic(conversationService: service);

      await logic.loadConversations();
      expect(logic.hasMore.value, isFalse, reason: '首屏不足整页即到底');

      await logic.loadMoreConversations();
      expect(service.requestedPages, [1]);
    });
  });
}
