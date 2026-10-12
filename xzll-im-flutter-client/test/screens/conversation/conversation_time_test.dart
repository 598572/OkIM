import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_time.dart';

/// CH7W-001 会话时间统一格式化单测：
/// 今天 HH:mm / 昨天 / 周X（与搜索/收藏一致）/ M月D日 / yyyy年M月D日；
/// 非法/旧格式数据原样兜底。
void main() {
  group('formatConversationTime', () {
    test('今天显示 HH:mm', () {
      final now = DateTime.now();
      final ts = DateTime(now.year, now.month, now.day, 14, 30)
          .millisecondsSinceEpoch
          .toString();
      expect(formatConversationTime(ts), '14:30');
    });

    test('昨天显示「昨天」', () {
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 9, 5);
      expect(
        formatConversationTime(
          yesterday.millisecondsSinceEpoch.toString(),
        ),
        '昨天',
      );
    });

    test('一周内显示周X（与搜索/收藏的「周一」写法一致）', () {
      final now = DateTime.now();
      // 3 天前：diffDays = 3
      final past = DateTime(now.year, now.month, now.day - 3, 12, 0);
      const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
      final expectText = weekdays[past.weekday - 1];
      expect(
        formatConversationTime(past.millisecondsSinceEpoch.toString()),
        expectText,
      );
    });

    test('同年更早显示 M月D日', () {
      final now = DateTime.now();
      // 30 天前（若跨月仍同年或跨年，取「同年」断言逻辑）
      final past = DateTime(now.year, 1, 1, 8, 0);
      final diffDays = DateTime(now.year, now.month, now.day)
          .difference(DateTime(past.year, past.month, past.day))
          .inDays;
      if (diffDays > 7) {
        final expected = past.year == now.year
            ? '${past.month}月${past.day}日'
            : '${past.year}年${past.month}月${past.day}日';
        expect(
          formatConversationTime(past.millisecondsSinceEpoch.toString()),
          expected,
        );
      }
    });

    test('跨年显示 yyyy年M月D日', () {
      final now = DateTime.now();
      final past = DateTime(now.year - 1, 12, 31, 23, 59);
      expect(
        formatConversationTime(past.millisecondsSinceEpoch.toString()),
        '${past.year}年12月31日',
      );
    });

    test('非法毫秒字符串原样返回（旧 HH:mm 数据兜底）', () {
      expect(formatConversationTime('14:30'), '14:30');
      expect(formatConversationTime('昨天'), '昨天');
      expect(formatConversationTime(''), '');
      expect(formatConversationTime('not-a-time'), 'not-a-time');
      expect(formatConversationTime('0'), '0');
    });

        test('秒级值（本地会话表写入路径）兼容为毫秒展示', () {
      // SDK insertOrUpdateConversation 写入的是秒（now ~/ 1000），
      // 首帧本地渲染曾原样显示「1791528748」数字串
      final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final formatted = formatConversationTime('$seconds');
      expect(formatted, contains(':'), reason: '今天的秒级时间应格式化为 HH:mm');
      expect(formatted, isNot(equals('$seconds')));
    });

    test('明显非法年份的毫秒值原样返回', () {
      // 99999999999999 毫秒 → 年份超出 2000-2100 范围
      expect(
        formatConversationTime('99999999999999'),
        '99999999999999',
      );
    });
  });
}
