import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_merger.dart';

/// MessageMerger 单测（fix-client-ui-quality：从 chat_logic 抽出的纯函数）。
///
/// 钉住 IM 最易出的三类 bug：丢消息 / 重复 / 状态错乱。此前零覆盖。
void main() {
  group('mergeKey', () {
    test('MK1: msgId 非空 → 服务端 key（优先级最高，即便 clientMsgId 也在）', () {
      final key = MessageMerger.mergeKey(_msg(msgId: 's1', clientMsgId: 'c1'));
      expect(key, 's:s1');
    });

    test('MK2: msgId 空、clientMsgId 非空 → 客户端 key', () {
      final key = MessageMerger.mergeKey(_msg(clientMsgId: 'c1'));
      expect(key, 'c:c1');
    });

    test('MK3: msgId/clientMsgId 都空 → 临时五字段兜底 key', () {
      final m = _msg(
        content: 'hello',
        fromUserId: 'u1',
        toUserId: 'u2',
        chatId: 'c0',
        timestamp: DateTime(2026, 8, 7, 12, 0),
      );
      final key = MessageMerger.mergeKey(m);
      expect(key, startsWith('tmp:'));
      // 前四段可读字段直接出现（content.hashCode 在单次运行内确定）
      expect(key, contains('c0:u1:u2'));

      // 相同五字段 → 同 key（去重前提成立）
      final sameKey = MessageMerger.mergeKey(_msg(
        content: 'hello',
        fromUserId: 'u1',
        toUserId: 'u2',
        chatId: 'c0',
        timestamp: DateTime(2026, 8, 7, 12, 0),
      ));
      expect(sameKey, key);

      // 改 content → key 变（不同内容可区分）
      final changedKey = MessageMerger.mergeKey(_msg(
        content: 'changed',
        fromUserId: 'u1',
        toUserId: 'u2',
        chatId: 'c0',
        timestamp: DateTime(2026, 8, 7, 12, 0),
      ));
      expect(changedKey, isNot(key));
    });
  });

  group('mergeMessage', () {
    test('MM1: 新消息字段非空 → 覆盖旧值', () {
      final old = _msg(
        clientMsgId: 'c1',
        msgId: '',
        content: 'old',
        status: MessageStatus.sending,
        withdrawStatus: MessageWithdrawStatus.no,
      );
      final neu = _msg(
        clientMsgId: 'c2',
        msgId: 's2',
        content: 'new',
        status: MessageStatus.serverReceived,
        withdrawStatus: MessageWithdrawStatus.yes,
      );
      final merged = MessageMerger.mergeMessage(old, neu);
      expect(merged.clientMsgId, 'c2');
      expect(merged.msgId, 's2');
      expect(merged.content, 'new');
      expect(merged.status, MessageStatus.serverReceived);
      expect(merged.withdrawStatus, MessageWithdrawStatus.yes);
    });

    test('MM2: 新消息 clientMsgId/msgId/content 空 → 保留旧值', () {
      final old = _msg(
        clientMsgId: 'c1',
        msgId: 's1',
        content: 'keep',
        status: MessageStatus.sending,
      );
      final neu = _msg(
        clientMsgId: '',
        msgId: '',
        content: '',
        status: MessageStatus.serverReceived,
      );
      final merged = MessageMerger.mergeMessage(old, neu);
      expect(merged.clientMsgId, 'c1');
      expect(merged.msgId, 's1');
      expect(merged.content, 'keep');
      // status 永远以新为准（不"保留旧"）
      expect(merged.status, MessageStatus.serverReceived);
    });

    test('MM3: status 只升不降；撤回态保持（fix-c2c-read-flaky）', () {
      // 旧=已读/未撤回；新=未读/已撤回。
      // 关键语义：撤回态必须以新为准（已撤回保持已撤回，不被旧行回退）；
      // status 只升不降：已读(4) 不被更"旧"的未读(3) 覆盖（重进历史合并不降级）。
      final old = _msg(
        status: MessageStatus.readed,
        withdrawStatus: MessageWithdrawStatus.no,
      );
      final neu = _msg(
        status: MessageStatus.unRead,
        withdrawStatus: MessageWithdrawStatus.yes,
      );
      final merged = MessageMerger.mergeMessage(old, neu);
      expect(merged.withdrawStatus, MessageWithdrawStatus.yes,
          reason: '撤回态必须保留，消息仍显示已撤回');
      expect(merged.status, MessageStatus.readed,
          reason: '已读(4) 不被历史未读(3) 覆盖，status 只升不降');
    });

    test('MM4: 旧消息身份字段（from/to/chatId/timestamp）被保留', () {
      // copyWith 在 oldMessage 上调用，未传字段一律沿用旧。
      final old = _msg(
        fromUserId: '1001',
        toUserId: '1002',
        chatId: 'g1',
        timestamp: DateTime(2026, 1, 1, 9, 0),
      );
      // 新消息身份字段为默认值（不同），merge 不应采用
      final neu = _msg(
        fromUserId: '9999',
        toUserId: '8888',
        chatId: 'other',
        timestamp: DateTime(2026, 8, 7, 12, 0),
      );
      final merged = MessageMerger.mergeMessage(old, neu);
      expect(merged.fromUserId, '1001');
      expect(merged.toUserId, '1002');
      expect(merged.chatId, 'g1');
      expect(merged.timestamp, DateTime(2026, 1, 1, 9, 0));
    });

    test('MM5: 新消息 readCount 非空 → 覆盖旧值（群已读人数合并）', () {
      // 回归：本地消息 readCount 为 null（不持久化），服务端历史带 readCount，
      // 合并后必须带上服务端已读数，否则气泡永远回退单勾。
      final old = _msg(msgId: 's1');
      final neu = _msg(msgId: 's1', readCount: 1);
      final merged = MessageMerger.mergeMessage(old, neu);
      expect(merged.readCount, 1);
    });

    test('MM6: 新消息 fromNickname/fromAvatar 非空 → 覆盖旧值（发送者信息合并）', () {
      final old = _msg(msgId: 's1', fromNickname: null, fromAvatar: null);
      final neu = _msg(
        msgId: 's1',
        fromNickname: '18211068791',
        fromAvatar: 'http://a/k70.png',
      );
      final merged = MessageMerger.mergeMessage(old, neu);
      expect(merged.fromNickname, '18211068791');
      expect(merged.fromAvatar, 'http://a/k70.png');
    });
  });

  group('mergeIntoList', () {
    test('ML1: replace=true → current 不参与（仅返回 incoming）', () {
      final cur = [_msg(msgId: 's1', content: 'cur')];
      final inc = [_msg(msgId: 's2', content: 'inc')];
      final out = MessageMerger.mergeIntoList(cur, inc, replace: true);
      expect(out.map((m) => m.msgId), ['s2']);
      expect(out.map((m) => m.content), ['inc']);
    });

    test('ML2: replace=false → current 作底，incoming 同 key 合并（字段以新为准）', () {
      final cur = [
        _msg(
          msgId: 's1',
          clientMsgId: 'c1',
          content: 'old',
          status: MessageStatus.sending,
        ),
      ];
      final inc = [
        _msg(
          msgId: 's1', // 同 key
          clientMsgId: 'c1',
          content: 'fresh',
          status: MessageStatus.serverReceived,
        ),
      ];
      final out = MessageMerger.mergeIntoList(cur, inc, replace: false);
      expect(out, hasLength(1));
      expect(out.first.content, 'fresh');
      expect(out.first.status, MessageStatus.serverReceived);
    });

    test('ML3: replace=false → current 内部同 key 也会去重（后者覆盖，非合并）', () {
      // 钉住一个易误判点：current 入桶时直接 []= 覆盖，不走 mergeMessage。
      final cur = [
        _msg(msgId: 's1', content: 'a'),
        _msg(msgId: 's1', content: 'b'), // 同 key，后者整条覆盖前者
      ];
      final out = MessageMerger.mergeIntoList(cur, const [], replace: false);
      expect(out, hasLength(1));
      expect(out.first.content, 'b');
    });

    test('ML4: 排序按 timestamp 升序', () {
      final t1 = DateTime(2026, 8, 7, 9);
      final t2 = DateTime(2026, 8, 7, 10);
      final t3 = DateTime(2026, 8, 7, 11);
      final inc = [
        _msg(msgId: 's3', timestamp: t3),
        _msg(msgId: 's1', timestamp: t1),
        _msg(msgId: 's2', timestamp: t2),
      ];
      final out = MessageMerger.mergeIntoList(const [], inc);
      expect(out.map((m) => m.msgId), ['s1', 's2', 's3']);
    });

    test('ML5: 同 timestamp → 按 mergeKey 字典序稳定排序', () {
      final t = DateTime(2026, 8, 7, 10);
      // mergeKey = 's:xxx'，字典序 's:s2' < 's:s5'
      final inc = [
        _msg(msgId: 's5', timestamp: t),
        _msg(msgId: 's2', timestamp: t),
      ];
      final out = MessageMerger.mergeIntoList(const [], inc);
      expect(out.map((m) => m.msgId), ['s2', 's5']);
    });

    test('ML6: 本地消息 + 服务端同 key 历史 → 合并后保留 readCount（群已读回归）', () {
      final cur = [_msg(msgId: 's1', content: '本地消息')];
      final inc = [_msg(msgId: 's1', content: '服务端历史', readCount: 1)];
      final out = MessageMerger.mergeIntoList(cur, inc, replace: false);
      expect(out, hasLength(1));
      expect(out.first.content, '服务端历史');
      expect(out.first.readCount, 1);
    });

    test('ML7: pending 行(msgId空) + 服务端历史行 → 合并为一条（对勾/已读双行回归）', () {
      final cur = [
        _msg(
          clientMsgId: 'c1',
          msgId: '',
          content: 'hi',
          fromUserId: '1001',
          chatId: 'g1',
        ),
      ];
      final inc = [
        _msg(
          clientMsgId: '',
          msgId: 's1',
          content: 'hi',
          fromUserId: '1001',
          chatId: 'g1',
          readCount: 0,
        ),
      ];
      final out = MessageMerger.mergeIntoList(cur, inc, replace: false);
      expect(out, hasLength(1));
      expect(out.first.msgId, 's1');
      expect(out.first.clientMsgId, 'c1');
      expect(out.first.readCount, 0);
    });

    test('ML8: 服务端历史带 clientMsgId 时按 clientMsgId 关联 pending 行', () {
      final cur = [
        _msg(clientMsgId: 'c1', msgId: '', content: 'hi', chatId: 'g1'),
      ];
      final inc = [
        _msg(clientMsgId: 'c1', msgId: 's1', content: 'hi', chatId: 'g1'),
      ];
      final out = MessageMerger.mergeIntoList(cur, inc, replace: false);
      expect(out, hasLength(1));
      expect(out.first.msgId, 's1');
    });

    test('ML9: 多条同内容 pending + 单条 incoming → FIFO 关联第一条，其余保留', () {
      final cur = [
        _msg(clientMsgId: 'c1', msgId: '', content: 'hi', chatId: 'g1'),
        _msg(clientMsgId: 'c2', msgId: '', content: 'hi', chatId: 'g1'),
      ];
      final inc = [
        _msg(clientMsgId: '', msgId: 's1', content: 'hi', chatId: 'g1'),
      ];
      final out = MessageMerger.mergeIntoList(cur, inc, replace: false);
      // FIFO：c1 关联 s1 回填 msgId；c2 仍是 pending（msgId 空），共 2 条不重复
      expect(out, hasLength(2));
      final matched = out.firstWhere((m) => m.clientMsgId == 'c1');
      expect(matched.msgId, 's1');
      final pending = out.firstWhere((m) => m.clientMsgId == 'c2');
      expect(pending.msgId, isEmpty);
    });

    test('ML10: 多条同内容 pending + 多条同内容 incoming → 按序 FIFO 逐条回填不重复', () {
      final cur = [
        _msg(clientMsgId: 'c1', msgId: '', content: '哦哦哦', chatId: 'g1'),
        _msg(clientMsgId: 'c2', msgId: '', content: '哦哦哦', chatId: 'g1'),
      ];
      final inc = [
        _msg(clientMsgId: '', msgId: 's1', content: '哦哦哦', chatId: 'g1'),
        _msg(clientMsgId: '', msgId: 's2', content: '哦哦哦', chatId: 'g1'),
      ];
      final out = MessageMerger.mergeIntoList(cur, inc, replace: false);

      // 两条 pending 都被服务端行回填 msgId（FIFO 顺序 c1→s1、c2→s2），无重复行
      expect(out, hasLength(2));
      final m1 = out.firstWhere((m) => m.clientMsgId == 'c1');
      final m2 = out.firstWhere((m) => m.clientMsgId == 'c2');
      expect(m1.msgId, 's1');
      expect(m2.msgId, 's2');
    });
  });
}

/// 本地最小构造工厂：只填 merger 关心的字段。
/// 不复用 helpers/makeMessage（其 fromUserId/content/timestamp 固定，灵活性不足）。
ChatMessage _msg({
  String clientMsgId = '',
  String msgId = '',
  String content = 'hi',
  String fromUserId = '1001',
  String toUserId = '1002',
  String chatId = '100-1-1001-1002',
  DateTime? timestamp,
  MessageStatus status = MessageStatus.sending,
  MessageWithdrawStatus withdrawStatus = MessageWithdrawStatus.no,
  int? readCount,
  String? fromNickname,
  String? fromAvatar,
}) {
  return ChatMessage(
    clientMsgId: clientMsgId,
    msgId: msgId,
    content: content,
    fromUserId: fromUserId,
    toUserId: toUserId,
    type: 1,
    status: status,
    timestamp: timestamp ?? DateTime(2026, 8, 7, 12, 0),
    chatId: chatId,
    withdrawStatus: withdrawStatus,
    readCount: readCount,
    fromNickname: fromNickname,
    fromAvatar: fromAvatar,
  );
}
