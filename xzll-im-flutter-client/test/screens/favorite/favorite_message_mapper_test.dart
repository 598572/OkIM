import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_message_mapper.dart';

void main() {
  group('favoriteServerRecordToChatMessage', () {
    test('映射服务端契约字段到 ChatMessage', () {
      final record = <String, dynamic>{
        'msgId': 'm1',
        'fromUserId': '100',
        'toUserId': '200',
        'chatId': '100-1-100-200',
        'msgType': 1,
        'msgContent': 'hello',
        'groupId': null,
        'createTime': '2026-08-10T10:00',
      };

      final message = favoriteServerRecordToChatMessage(record);

      expect(message.msgId, 'm1');
      expect(message.fromUserId, '100');
      expect(message.toUserId, '200');
      expect(message.chatId, '100-1-100-200');
      expect(message.type, MessageType.text.code);
      expect(message.content, 'hello');
    });

    test('缺字段时兜底为空串/文本类型', () {
      final message = favoriteServerRecordToChatMessage(<String, dynamic>{});
      expect(message.msgId, '');
      expect(message.content, '');
      expect(message.fromUserId, '');
      expect(message.type, MessageType.text.code);
    });
  });

  group('mergeFavoriteMessages', () {
    ChatMessage msg(String id, String content) => ChatMessage(
      clientMsgId: '',
      msgId: id,
      content: content,
      fromUserId: '100',
      toUserId: '200',
      type: 1,
      status: MessageStatus.serverReceived,
      timestamp: DateTime.now(),
      chatId: 'c1',
    );

    test('按 msgId 去重，服务端优先且顺序在前', () {
      final local = [msg('a', 'local-a'), msg('b', 'local-b')];
      final server = [msg('b', 'server-b'), msg('c', 'server-c')];

      final merged = mergeFavoriteMessages(local: local, server: server);

      expect(merged.map((m) => m.msgId).toList(), ['b', 'c', 'a']);
      expect(merged.first.content, 'server-b');
    });

    test('服务端为空时保留本地列表', () {
      final local = [msg('a', 'local-a')];
      final merged = mergeFavoriteMessages(local: local, server: []);
      expect(merged.single.msgId, 'a');
    });

    test('本地为空时使用服务端列表', () {
      final server = [msg('a', 'server-a')];
      final merged = mergeFavoriteMessages(local: [], server: server);
      expect(merged.single.msgId, 'a');
    });

    test('空 msgId 记录不参与合并', () {
      final local = [msg('', 'empty')];
      final merged = mergeFavoriteMessages(local: local, server: []);
      expect(merged, isEmpty);
    });
  });

  group('resolveFavoriteSourceNames（fetcher 注入）', () {
    ChatMessage favOf(String chatId, String from, String to) => ChatMessage(
      clientMsgId: '',
      msgId: 'm-$from-$to',
      content: 'x',
      fromUserId: from,
      toUserId: to,
      type: 1,
      status: MessageStatus.serverReceived,
      timestamp: DateTime.now(),
      chatId: chatId,
    );

    Future<FavoriteSourceResolution> resolve({
      required List<ChatMessage> messages,
      String me = '1465',
      Map<String, String> local = const {},
      Map<String, String> Function(List<String> userIds)? users,
      Map<String, String> Function()? groupList,
      Map<String, String> Function(String groupId)? groupInfo,
      List<String>? errors,
    }) {
      return resolveFavoriteSourceNames(
        messages: messages,
        currentUserId: me,
        localNames: local,
        fetchUserNames: (ids) async => users?.call(ids) ?? {},
        fetchGroupListNames: () async => groupList?.call() ?? {},
        fetchGroupInfoNames: (gid) async => groupInfo?.call(gid) ?? {},
        onError: errors == null ? null : errors.add,
      );
    }

    test('本地会话列表命中：不发任何网络请求', () async {
      final r = await resolve(
        messages: [favOf('100-1-1465-1480', '1465', '1480')],
        local: {'1480': '林小风'},
      );
      expect(r.resolved, {'1480': '林小风'});
      expect(r.unresolved, isEmpty);
    });

    test('本地未命中 → 批量用户接口补齐（fullName 优先由 fetcher 决定）', () async {
      final r = await resolve(
        messages: [favOf('100-1-1465-1480', '1465', '1480')],
        users: (ids) {
          expect(ids, ['1480']);
          return {'1480': '王小明（全名）'};
        },
      );
      expect(r.resolved, {'1480': '王小明（全名）'});
      expect(r.unresolved, isEmpty);
    });

    test('群 key：群列表批量补齐，仍缺的逐群单查兜底', () async {
      final groupA = '1934567890123456789';
      final groupB = '1934567890123456790';
      final r = await resolve(
        messages: [
          favOf('100-2-$groupA', 'u1', 'u2'),
          favOf('100-2-$groupB', 'u1', 'u2'),
        ],
        groupList: () => {groupA: '群A'},
        groupInfo: (gid) => {gid: '群B（单查）'},
      );
      expect(r.resolved[groupA], '群A');
      expect(r.resolved[groupB], '群B（单查）');
      expect(r.unresolved, isEmpty);
    });

    test('全部失败：fetcher 抛错不中断，key 进 unresolved 并记 error 日志', () async {
      final errors = <String>[];
      final r = await resolve(
        messages: [favOf('100-1-1465-1480', '1465', '1480')],
        users: (ids) => throw Exception('network down'),
        errors: errors,
      );
      expect(r.resolved, isEmpty);
      expect(r.unresolved, {'1480'});
      expect(errors, isNotEmpty);
      expect(errors.single, contains('network down'));
    });

    test('解析结果整体返回，供调用方一次性写状态（UI 刷新由 RxMap 驱动）', () async {
      final r = await resolve(
        messages: [
          favOf('100-1-1465-1480', '1465', '1480'),
          favOf('100-1-1465-2092', '1465', '2092'),
        ],
        users: (ids) => {'1480': 'A', '2092': 'B'},
      );
      expect(r.resolved, {'1480': 'A', '2092': 'B'});
    });
  });

  group('groupIdFromChatId', () {
    test('群 chatId（100-2-{groupId}）解析出群 ID', () {
      expect(groupIdFromChatId('100-2-888001'), '888001');
    });

    test('C2C chatId（100-1-a-b）返回 null', () {
      expect(groupIdFromChatId('100-1-100-200'), isNull);
    });

    test('空串/段数不足/非 100-2 前缀均返回 null', () {
      expect(groupIdFromChatId(''), isNull);
      expect(groupIdFromChatId('100'), isNull);
      expect(groupIdFromChatId('200-2-1'), isNull);
      expect(groupIdFromChatId('100-2-'), isNull);
    });
  });

  group('收藏来源显示名（ch7 修复：12 位 userId 不友好）', () {
    ChatMessage fav(String chatId, String from, String to) => ChatMessage(
      clientMsgId: '',
      msgId: 'm-$from-$to',
      content: 'x',
      fromUserId: from,
      toUserId: to,
      type: 1,
      status: MessageStatus.serverReceived,
      timestamp: DateTime.now(),
      chatId: chatId,
    );

    test('favoriteSourceKey：群聊收藏取 groupId', () {
      expect(favoriteSourceKey(fav('100-2-888001', '100', '0'), '100'),
          '888001');
    });

    test('favoriteSourceKey：c2c 收藏取对端 userId（自己发的取 to，收到的取 from）', () {
      expect(favoriteSourceKey(fav('100-1-100-200', '100', '200'), '100'),
          '200');
      expect(favoriteSourceKey(fav('100-1-100-200', '200', '100'), '100'),
          '200');
    });

    test('favoriteSourceKey：me 为空/不一致时确定性退化（不抛错、不取空）', () {
      // me 为空且 from/to 恰为 chatId 双侧：无法判定对端 → 确定性退化取 from
      //（真机链路由 controller 的 me 兜底链保证 me 非空命中，见 logic 测试）
      expect(
          favoriteSourceKey(
              fav('100-1-146537663488-148047210496', '146537663488',
                  '148047210496'),
              ''),
          '146537663488');
      // me 与 from/to 都对不上：同样退化取 from（发送者）
      expect(
          favoriteSourceKey(
              fav('100-1-146537663488-148047210496', '146537663488',
                  '148047210496'),
              '001'),
          '146537663488');
      // from/to 之一不在 chatId 双侧内 → 剔除该侧取另一侧（能对出对端）
      expect(favoriteSourceKey(fav('100-1-1465-1480', '999', '1465'), ''),
          '1480');
    });

    test('favoriteSourceKey：from/to 全缺时退 chatId 第二侧，群 chatId 不受影响', () {
      expect(favoriteSourceKey(fav('100-1-1465-1480', '', ''), 'me'),
          '1480');
      expect(favoriteSourceKey(fav('', '', ''), 'me'), '');
    });

    test('c2cUserIdsFromChatId：解析 c2c 双侧，群/畸形返回 null', () {
      expect(c2cUserIdsFromChatId('100-1-1465-1480'), ['1465', '1480']);
      expect(c2cUserIdsFromChatId('100-2-888001'), isNull);
      expect(c2cUserIdsFromChatId('100-1-a'), isNull);
      expect(c2cUserIdsFromChatId(''), isNull);
    });

    test('favoriteSourceDisplayName：本地映射命中返回昵称，未命中返回 null', () {
      const local = {'200': '林小风', '300': ''};
      expect(favoriteSourceDisplayName('200', local), '林小风');
      expect(favoriteSourceDisplayName('300', local), isNull);
      expect(favoriteSourceDisplayName('999', local), isNull);
      expect(favoriteSourceDisplayName('', local), isNull);
    });

    test('favoriteSourceFallback：长 ID 截前 6 位，短 ID 原样，空兜底未知来源', () {
      expect(favoriteSourceFallback('100200300405'), '100200');
      expect(favoriteSourceFallback('123'), '123');
      expect(favoriteSourceFallback(''), '未知来源');
    });
  });

/// ch7 问题1：收藏列表非文字消息显示一串 URL → 按类型显示摘要文案
group('favoriteDisplayText（ch7 修复：非文本收藏显示摘要文案）', () {
    test('文本显示原文', () {
      expect(favoriteDisplayText(1, '周五晚 8 点老地方见'), '周五晚 8 点老地方见');
      expect(favoriteDisplayText(1, '  空白修剪  '), '空白修剪');
    });

    test('图片/视频/表情/链接显示占位文案，不透出 URL', () {
      expect(favoriteDisplayText(4, '{"filePath":"http://a.b/x.jpg"}'), '[图片]');
      expect(
          favoriteDisplayText(
              5, '{"filePath":"http://a.b/v.mp4","duration":10}'),
          '[视频]');
      expect(favoriteDisplayText(7, '{"emojiCode":"smile"}'), '[表情]');
      expect(favoriteDisplayText(8, '{"url":"http://a.b"}'), '[链接]');
    });

    test('语音展示时长', () {
      expect(favoriteDisplayText(2, '{"filePath":"/v.amr","duration":23}'),
          '[语音] 23"');
      expect(favoriteDisplayText(2, '{"filePath":"/v.amr"}'), '[语音]');
      expect(favoriteDisplayText(2, ''), '[语音]');
    });

    test('位置展示地址（缺省仅占位）', () {
      expect(favoriteDisplayText(3, '{"lat":1,"lng":2,"address":"万象城"}'),
          '[位置] 万象城');
      expect(favoriteDisplayText(3, '{"lat":1,"lng":2}'), '[位置]');
    });

    test('文件展示文件名：JSON fileName / 裸路径取 basename', () {
      expect(favoriteDisplayText(6, '{"fileName":"周报.docx"}'), '[文件] 周报.docx');
      expect(favoriteDisplayText(6, '/storage/emulated/0/Download/a.pdf'),
          '[文件] a.pdf');
      expect(favoriteDisplayText(6, ''), '[文件]');
    });

    test('未知类型/空类型兜底 [消息]', () {
      expect(favoriteDisplayText(99, 'http://x'), '[消息]');
      expect(favoriteDisplayText(null, 'http://x'), '[消息]');
    });
  });

}