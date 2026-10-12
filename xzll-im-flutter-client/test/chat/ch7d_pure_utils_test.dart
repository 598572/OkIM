import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/deliv_status_mapper.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/reaction_store.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/sticker_parser.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/time_divider_policy.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_deliv_state.dart';

void main() {
  group('StickerParser.parse（[stk:emoji] 约定）', () {
    test('合法大表情返回 emoji', () {
      expect(StickerParser.parse('[stk:😀]'), '😀');
      expect(StickerParser.parse('[stk:🎉]'), '🎉');
      expect(StickerParser.parse('  [stk:👍]  '), '👍'); // 容忍首尾空白
    });

    test('普通文本返回 null', () {
      expect(StickerParser.parse('你好'), isNull);
      expect(StickerParser.parse('[stk:😀] 追加文字'), isNull);
      expect(StickerParser.parse('前缀 [stk:😀]'), isNull);
      expect(StickerParser.parse(''), isNull);
    });

    test('空表情非法，返回 null', () {
      expect(StickerParser.parse('[stk:]'), isNull);
      expect(StickerParser.parse('[stk: ]'), isNull);
    });
  });

  group('mapMessageStatusToDeliv（送达状态映射）', () {
    test('sending→sending，fail→failed，readed→read', () {
      expect(mapMessageStatusToDeliv(MessageStatus.sending),
          OkDelivStatus.sending);
      expect(
          mapMessageStatusToDeliv(MessageStatus.fail), OkDelivStatus.failed);
      expect(
          mapMessageStatusToDeliv(MessageStatus.readed), OkDelivStatus.read);
    });

    test('serverReceived/offLine/unRead/withdraw→sent（灰单勾）', () {
      expect(mapMessageStatusToDeliv(MessageStatus.serverReceived),
          OkDelivStatus.sent);
      expect(mapMessageStatusToDeliv(MessageStatus.offLine),
          OkDelivStatus.sent);
      expect(
          mapMessageStatusToDeliv(MessageStatus.unRead), OkDelivStatus.sent);
      expect(mapMessageStatusToDeliv(MessageStatus.withdraw),
          OkDelivStatus.sent);
    });
  });

  group('TimeDividerPolicy.shouldShowDivider（时间分割线）', () {
    ChatMessage msgAt(DateTime t) => ChatMessage(
          clientMsgId: 'c${t.millisecondsSinceEpoch}',
          msgId: 'm${t.millisecondsSinceEpoch}',
          fromUserId: 'u1',
          toUserId: 'u2',
          chatId: 'c1',
          type: 1,
          content: 'hi',
          timestamp: t,
        );

    test('间隔 ≤5 分钟且同天 → 不显示', () {
      final base = DateTime(2026, 8, 24, 10, 0, 0);
      expect(
          TimeDividerPolicy.shouldShowDivider(
              msgAt(base), msgAt(base.add(const Duration(minutes: 5)))),
          isFalse);
      expect(TimeDividerPolicy.shouldShowDivider(null, msgAt(base)), isFalse);
    });

    test('间隔 >5 分钟 → 显示', () {
      final base = DateTime(2026, 8, 24, 10, 0, 0);
      expect(
          TimeDividerPolicy.shouldShowDivider(
              msgAt(base), msgAt(base.add(const Duration(minutes: 5, seconds: 1)))),
          isTrue);
    });

    test('跨天（间隔 <5 分钟）→ 显示', () {
      final base = DateTime(2026, 8, 24, 23, 59, 0);
      expect(
          TimeDividerPolicy.shouldShowDivider(
              msgAt(base), msgAt(base.add(const Duration(minutes: 2)))),
          isTrue);
    });
  });

  group('ReactionStore.key（reaction 存储 key）', () {
    test('msgId 优先', () {
      expect(ReactionStore.key('srv1', 'cli1'), 'srv1');
    });

    test('msgId 空 → 回退 clientMsgId', () {
      expect(ReactionStore.key('', 'cli1'), 'cli1');
    });

    test('两 id 均空 → null（不存储）', () {
      expect(ReactionStore.key('', ''), isNull);
    });
  });
}
