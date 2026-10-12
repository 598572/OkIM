import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_logic.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_view.dart';

SearchMessageItem _item(
  String chatId,
  String fromUserId,
  String toUserId, {
  String msgId = 'm1',
  String content = 'hello world',
  int type = 1,
  String? groupId,
  int timestamp = 1724388000000,
}) {
  return SearchMessageItem(
    msgId: msgId,
    content: content,
    fromUserId: fromUserId,
    toUserId: toUserId,
    chatId: chatId,
    groupId: groupId,
    type: type,
    timestamp: timestamp,
    status: 2,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SearchMessageItem.fromJson', () {
    test('服务端字段映射到客户端字段（msgContent/msgFormat/msgCreateTime）', () {
      final item = SearchMessageItem.fromJson({
        'msgId': 'm1',
        'msgContent': 'hello world',
        'fromUserId': 'u1',
        'toUserId': 'u2',
        'chatId': '100-1-u1-u2',
        'msgFormat': 1,
        'msgCreateTime': 1724388000000,
        'msgStatus': 2,
      });
      expect(item.content, 'hello world');
      expect(item.type, 1);
      expect(item.timestamp, 1724388000000);
      expect(item.status, 2);
      expect(item.groupId, isNull);
      expect(
        item.toChatMessage().timestamp,
        DateTime.fromMillisecondsSinceEpoch(1724388000000),
      );
    });

    test('群消息映射 groupId，toUserId 缺省兜底空串', () {
      final item = SearchMessageItem.fromJson({
        'msgId': 'g1',
        'msgContent': '[图片] a.jpg',
        'fromUserId': 'u1',
        'chatId': '100-2-g123',
        'groupId': 'g123',
        'msgFormat': 4,
        'msgCreateTime': 1724388000000,
        'msgStatus': 0,
      });
      expect(item.groupId, 'g123');
      expect(item.toUserId, '');
      expect(item.type, 4);
      expect(item.content, '[图片] a.jpg');
    });
  });

  group('resolveSearchMeta', () {
    test('本地会话缓存命中：群名/对端昵称/头像直接取', () async {
      final meta = await resolveSearchMeta(
        items: [
          _item('100-2-g1', 'u1', '', groupId: 'g1'),
          _item('100-1-me-u2', 'u2', 'me'),
        ],
        currentUserId: 'me',
        localChats: {
          '100-2-g1': Conversation(
              name: '技术群',
              headImage: 'http://g',
              lastMessage: '',
              timestamp: '',
              userId: 'me',
              unreadCount: 0,
              groupId: 'g1',
              groupName: '技术群'),
          '100-1-me-u2': Conversation(
              name: '小明',
              headImage: 'http://a',
              lastMessage: '',
              timestamp: '',
              userId: 'me',
              unreadCount: 0,
              targetUserId: 'u2',
              targetUserName: '小明'),
        },
        fetchGroupNames: (_) async => {},
        fetchUserMeta: (_) async =>
            (names: <String, String>{}, avatars: <String, String>{}),
      );
      expect(meta.chatNames['100-2-g1'], '技术群');
      expect(meta.chatNames['100-1-me-u2'], '小明');
      expect(meta.chatAvatars['100-1-me-u2'], 'http://a');
    });

    test('群名缺失走 fetchGroupNames 补齐（chatId 重建）+ 发送者昵称/头像', () async {
      final meta = await resolveSearchMeta(
        items: [_item('100-2-g9', 'u1', '', groupId: 'g9')],
        currentUserId: 'me',
        localChats: {},
        fetchGroupNames: (ids) async => {'g9': '摸鱼群'},
        fetchUserMeta: (ids) async => (names: <String, String>{'u1': '阿伟'},
            avatars: <String, String>{'u1': 'http://avatar'}),
      );
      expect(meta.chatNames['100-2-g9'], '摸鱼群');
      expect(meta.senderNames['u1'], '阿伟');
      expect(meta.senderAvatars['u1'], 'http://avatar');
    });

    test('c2c 对端名/头像从批量用户补齐并映射为会话名', () async {
      final meta = await resolveSearchMeta(
        items: [_item('100-1-me-u5', 'u5', 'me')],
        currentUserId: 'me',
        localChats: {},
        fetchGroupNames: (_) async => {},
        fetchUserMeta: (ids) async => (names: <String, String>{'u5': '王五'},
            avatars: <String, String>{'u5': 'http://w'}),
      );
      expect(meta.chatNames['100-1-me-u5'], '王五');
      expect(meta.chatAvatars['100-1-me-u5'], 'http://w');
      expect(meta.senderNames['u5'], '王五');
    });
  });

  group('GlobalSearchLogic 状态流转（CH7W-007 失败清空 / CH7W-008 成功重置）', () {
    late GlobalSearchLogic logic;
    late bool failNext;

    setUp(() {
      Get.testMode = true;
      Get.reset();
      final appData = AppData();
      appData.user.value = User(id: 'me', userName: 'me');
      Get.put<AppData>(appData);
      failNext = false;
      logic = Get.put(GlobalSearchLogic(
        // 注入可编排的 searchMessages fetcher（UserApi.searchMessages 为
        // 静态方法无注入点，本注入仅用于单测，不影响生产调用方）
        searchMessages:
            ({required String keyword, required int page, required int size}) async {
          if (failNext) {
            failNext = false;
            throw Exception('network error');
          }
          // 搜「zzz」模拟空结果（未找到，不算失败）
          if (keyword == 'zzz') {
            return {'total': 0, 'hasMore': false, 'messages': []};
          }
          return {
            'total': 1,
            'hasMore': false,
            'messages': [
              {
                'msgId': 'm1',
                'msgContent': '内容-$keyword',
                'fromUserId': 'u2',
                'toUserId': 'me',
                'chatId': '100-1-me-u2',
                'msgFormat': 1,
                'msgCreateTime': 1724388000000,
                'msgStatus': 2,
              },
            ],
          };
        },
      ));
    });

    tearDown(() {
      Get.delete<GlobalSearchLogic>(force: true);
      Get.delete<AppData>(force: true);
      Get.reset();
    });

    test('CH7W-007: 断网搜新词，旧结果不残留且出现失败态', () async {
      // 先成功：搜「苹果」出结果
      await logic.search('苹果');
      expect(logic.searchGroups, isNotEmpty);
      expect(logic.searchFailed.value, isFalse);

      // 断网：搜「香蕉」失败
      failNext = true;
      await logic.search('香蕉');
      expect(logic.searchGroups, isEmpty,
          reason: '失败后不应残留上一词「苹果」的旧列表');
      expect(logic.searchFailed.value, isTrue);
    });

    test('CH7W-008: 失败后成功搜索重置 searchFailed', () async {
      // 断网失败
      failNext = true;
      await logic.search('香蕉');
      expect(logic.searchFailed.value, isTrue);

      // 恢复网络：搜不存在的词（空结果 = 未找到，不是失败）
      await logic.search('zzz');
      expect(logic.searchFailed.value, isFalse,
          reason: '成功路径（含空结果）必须重置失败标志');
      expect(logic.searchGroups, isEmpty);
    });
  });

  group('复核修复批 P1（_debounce 未接 onClose）', () {
    test('onClose 后触发防抖搜索：Timer 被取消，无异常', () async {
      Get.testMode = true;
      Get.reset();
      final appData = AppData();
      appData.user.value = User(id: 'me', userName: 'me');
      Get.put<AppData>(appData);
      final l = Get.put(GlobalSearchLogic());

      final errors = <Object>[];
      await runZonedGuarded(() async {
        l.debounceSearch('abc');
        l.onClose(); // 页面 pop：必须取消防抖 Timer
        await Future.delayed(const Duration(milliseconds: 700));
      }, (e, s) => errors.add(e));
      expect(errors, isEmpty,
          reason: 'onClose 必须取消 _debounce，pop 后 500ms 回调不得访问已销毁 controller');
    });

    test('请求在途时 dispose：返回后不再写 Rx，无异常', () async {
      Get.testMode = true;
      Get.reset();
      final appData = AppData();
      appData.user.value = User(id: 'me', userName: 'me');
      Get.put<AppData>(appData);
      final gate = Completer<Map<String, dynamic>?>();
      final l = Get.put(GlobalSearchLogic(
        searchMessages: ({required keyword, required page, required size}) =>
            gate.future,
      ));

      final searchFuture = l.search('abc'); // 请求挂起
      l.onClose(); // dispose
      gate.complete({'total': 0, 'hasMore': false, 'messages': []}); // 请求返回

      final errors = <Object>[];
      await runZonedGuarded(() async {
        await searchFuture;
        await Future.delayed(const Duration(milliseconds: 30));
      }, (e, s) => errors.add(e));
      expect(errors, isEmpty,
          reason: 'dispose 后请求返回不得再写已关闭的 Rx');
    });
  });

  group('GlobalSearchView', () {
    late GlobalSearchLogic logic;

    setUp(() {
      Get.testMode = true;
      Get.reset();
      final appData = AppData();
      appData.user.value = User(id: 'me', userName: 'me');
      Get.put<AppData>(appData);
      logic = Get.put(GlobalSearchLogic());
    });

    tearDown(() {
      Get.delete<GlobalSearchLogic>(force: true);
      Get.delete<AppData>(force: true);
      Get.reset();
    });

    void seedResults() {
      logic.keyword.value = 'hello';
      logic.searchGroups.assignAll([
        SearchGroupByChat(
          chatId: '100-1-me-u2',
          messages: [
            _item('100-1-me-u2', 'u2', 'me', content: 'hello world'),
          ],
          totalCount: 1,
        ),
      ]);
      logic.chatNames['100-1-me-u2'] = '小明';
      logic.senderNames['u2'] = '小明';
    }

    testWidgets('渲染会话分组标题 + 消息行 + 关键词高亮', (tester) async {
      seedResults();
      await tester.pumpWidget(const GetMaterialApp(home: GlobalSearchView()));
      await tester.pumpAndSettle();

      // 会话分组标题（会话名）
      expect(find.text('小明'), findsNWidgets(2)); // 标题 + c2c 发送者名
      expect(find.text('1条'), findsOneWidget);
      // 高亮关键词在 RichText 的 TextSpan 中
      final richTexts = tester
          .widgetList<RichText>(find.byType(RichText))
          .map((r) => r.text as TextSpan)
          .toList();
      expect(
        richTexts.any((span) => _findSpan(span, 'hello') != null),
        isTrue,
        reason: '关键词 hello 应被高亮为独立 TextSpan',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('点击消息行跳聊天并携带 jumpToMsgId + jumpToMessageRecord',
        (tester) async {
      seedResults();
      Conversation? captured;
      await tester.pumpWidget(GetMaterialApp(
        getPages: [
          GetPage(
            name: RouterName.chat,
            page: () {
              captured = Get.arguments as Conversation?;
              return const Scaffold(body: Text('chat-stub'));
            },
          ),
        ],
        home: const GlobalSearchView(),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('小明').last);
      await tester.pumpAndSettle();

      expect(Get.currentRoute, RouterName.chat);
      expect(captured, isNotNull);
      expect(captured!.jumpToMsgId, 'm1');
      expect(captured!.jumpToMessageRecord, isNotNull);
      expect(captured!.targetUserId, 'u2');
      expect(captured!.name, '小明');
      expect(tester.takeException(), isNull);
    });

    testWidgets('CH7W-021: 加载更多时列表底部显示加载行', (tester) async {
      // 注入永不完成的 fetcher，让 loadMore 的「进行中」状态稳定可断言
      final gate = Completer<void>();
      Get.delete<GlobalSearchLogic>(force: true);
      logic = Get.put(GlobalSearchLogic(
        searchMessages: ({required keyword, required page, required size}) =>
            gate.future.then<Map<String, dynamic>?>((_) => null),
      ));
      seedResults();
      logic.hasMore.value = true;
      await tester.pumpWidget(const GetMaterialApp(home: GlobalSearchView()));
      await tester.pumpAndSettle();

      // 触发加载更多（不 await：断言请求进行中的底部加载行）
      logic.loadMore();
      await tester.pump();

      expect(find.text('加载中...'), findsOneWidget,
          reason: 'hasMore && isSearching 时列表底部应显示加载行');
      expect(tester.takeException(), isNull);
    });
  });
}

TextSpan? _findSpan(TextSpan span, String text) {
  if (span.text == text) return span;
  for (final c in span.children ?? <InlineSpan>[]) {
    if (c is TextSpan) {
      final found = _findSpan(c, text);
      if (found != null) return found;
    }
  }
  return null;
}
