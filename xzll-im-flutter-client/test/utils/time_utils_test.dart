import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/time_utils.dart';

/// `TimeUtils` 单测。
///
/// `formatTime` 完全纯函数。其余方法内部读 `DateTime.now()`，本测试用
/// 相对 `now` 构造输入并在断言里同步推导期望值，时间点取正午 12:00 以远离
/// 跨日边界；相对时间用整 Duration + ε 容差，避免微秒级竞态翻转分支。
String _weekdayCN(int w) => switch (w) {
  DateTime.monday => '周一',
  DateTime.tuesday => '周二',
  DateTime.wednesday => '周三',
  DateTime.thursday => '周四',
  DateTime.friday => '周五',
  DateTime.saturday => '周六',
  DateTime.sunday => '周日',
  _ => '',
};

void main() {
  group('TimeUtils.formatTime', () {
    test('时/分补零到两位', () {
      expect(TimeUtils.formatTime(DateTime(2026, 8, 7, 9, 5)), '09:05');
    });

    test('00:00 边界', () {
      expect(TimeUtils.formatTime(DateTime(2026, 8, 7, 0, 0)), '00:00');
    });

    test('23:59 边界', () {
      expect(TimeUtils.formatTime(DateTime(2026, 8, 7, 23, 59)), '23:59');
    });

    test('两位时/分不多补零', () {
      expect(TimeUtils.formatTime(DateTime(2026, 8, 7, 12, 30)), '12:30');
    });
  });

  group('TimeUtils.formatDateTime', () {
    final now = DateTime.now();
    final todayNoon = DateTime(now.year, now.month, now.day, 12, 0);

    test('今天 → "今天 HH:mm"', () {
      expect(
        TimeUtils.formatDateTime(todayNoon),
        '今天 ${TimeUtils.formatTime(todayNoon)}',
      );
    });

    test('昨天 → "昨天 HH:mm"', () {
      final y = todayNoon.subtract(const Duration(days: 1));
      expect(TimeUtils.formatDateTime(y), '昨天 ${TimeUtils.formatTime(y)}');
    });

    test('7 天内（3 天前）→ "周X HH:mm"', () {
      final d = todayNoon.subtract(const Duration(days: 3));
      expect(
        TimeUtils.formatDateTime(d),
        '${_weekdayCN(d.weekday)} ${TimeUtils.formatTime(d)}',
      );
    });

    test('今年且 >7 天 → "M月D日 HH:mm"（跨年则落到另一分支）', () {
      final d = todayNoon.subtract(const Duration(days: 15));
      if (d.year != now.year) {
        // 1 月初运行时 15 天前会跨到去年：此「今年」分支在该时段结构性不可达，
        // 改断言另一分支，保持测试恒绿。
        expect(
          TimeUtils.formatDateTime(d),
          '${d.year}年${d.month}月${d.day}日 ${TimeUtils.formatTime(d)}',
        );
        return;
      }
      expect(
        TimeUtils.formatDateTime(d),
        '${d.month}月${d.day}日 ${TimeUtils.formatTime(d)}',
      );
    });

    test('去年 → "yyyy年M月D日 HH:mm"', () {
      final d = todayNoon.subtract(const Duration(days: 400));
      expect(d.year < now.year, isTrue);
      expect(
        TimeUtils.formatDateTime(d),
        '${d.year}年${d.month}月${d.day}日 ${TimeUtils.formatTime(d)}',
      );
    });
  });

  group('TimeUtils.formatDate', () {
    final now = DateTime.now();
    final todayNoon = DateTime(now.year, now.month, now.day, 12, 0);

    test('今天 → "今天"', () {
      expect(TimeUtils.formatDate(todayNoon), '今天');
    });

    test('昨天 → "昨天"', () {
      expect(
        TimeUtils.formatDate(todayNoon.subtract(const Duration(days: 1))),
        '昨天',
      );
    });

    test('7 天内（3 天前）→ 仅周X', () {
      final d = todayNoon.subtract(const Duration(days: 3));
      expect(TimeUtils.formatDate(d), _weekdayCN(d.weekday));
    });

    test('今年且 >7 天 → "M月D日"（跨年则落到另一分支）', () {
      final d = todayNoon.subtract(const Duration(days: 15));
      if (d.year != now.year) {
        expect(TimeUtils.formatDate(d), '${d.year}年${d.month}月${d.day}日');
        return;
      }
      expect(TimeUtils.formatDate(d), '${d.month}月${d.day}日');
    });

    test('去年 → "yyyy年M月D日"', () {
      final d = todayNoon.subtract(const Duration(days: 400));
      expect(TimeUtils.formatDate(d), '${d.year}年${d.month}月${d.day}日');
    });
  });

  group('TimeUtils.formatRelativeTime', () {
    test('<60s → "刚刚"', () {
      final t = DateTime.now().subtract(const Duration(seconds: 2));
      expect(TimeUtils.formatRelativeTime(t), '刚刚');
    });

    test('分钟级 → "N分钟前"', () {
      final t = DateTime.now().subtract(const Duration(minutes: 5));
      expect(TimeUtils.formatRelativeTime(t), '5分钟前');
    });

    test('小时级 → "N小时前"', () {
      final t = DateTime.now().subtract(const Duration(hours: 2));
      expect(TimeUtils.formatRelativeTime(t), '2小时前');
    });

    test('天内（3 天）→ "N天前"', () {
      final t = DateTime.now().subtract(const Duration(days: 3));
      expect(TimeUtils.formatRelativeTime(t), '3天前');
    });

    test('>=7 天 → 委派给 formatDate', () {
      final t = DateTime.now().subtract(const Duration(days: 10));
      expect(TimeUtils.formatRelativeTime(t), TimeUtils.formatDate(t));
    });
  });

  group('TimeUtils.isToday / isYesterday', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 12, 0);
    final yesterday = today.subtract(const Duration(days: 1));
    final tomorrow = today.add(const Duration(days: 1));

    test('isToday: 今天 true / 昨天 false / 明天 false', () {
      expect(TimeUtils.isToday(today), isTrue);
      expect(TimeUtils.isToday(yesterday), isFalse);
      expect(TimeUtils.isToday(tomorrow), isFalse);
    });

    test('isYesterday: 昨天 true / 今天 false / 明天 false', () {
      expect(TimeUtils.isYesterday(yesterday), isTrue);
      expect(TimeUtils.isYesterday(today), isFalse);
      expect(TimeUtils.isYesterday(tomorrow), isFalse);
    });
  });

  group('TimeUtils.formatConversationTime (CH7W-001 会话列表时间展示层统一)', () {
    // 固定基准：2026-08-26 周三 10:00（注入 now，纯函数可单测）
    final now = DateTime(2026, 8, 26, 10, 0);

    test('今天 → HH:mm', () {
      expect(
        TimeUtils.formatConversationTime(DateTime(2026, 8, 26, 9, 5), now: now),
        '09:05',
      );
    });

    test('昨天 → 昨天', () {
      expect(
        TimeUtils.formatConversationTime(DateTime(2026, 8, 25, 23, 59), now: now),
        '昨天',
      );
    });

    test('前天（跨天边界）→ 周X（统一为「周X」非「星期X」）', () {
      // 2026-08-24 是周一
      expect(
        TimeUtils.formatConversationTime(DateTime(2026, 8, 24, 12, 0), now: now),
        '周一',
      );
    });

    test('6 天前 → 周X', () {
      // 2026-08-20 是周四
      expect(
        TimeUtils.formatConversationTime(DateTime(2026, 8, 20, 12, 0), now: now),
        '周四',
      );
    });

    test('7 天前（周X/M月D日 边界）→ M月D日', () {
      // 2026-08-19（周三），日历日差 7 不再显示周X
      expect(
        TimeUtils.formatConversationTime(DateTime(2026, 8, 19, 12, 0), now: now),
        '8月19日',
      );
    });

    test('同年非近期 → M月D日', () {
      expect(
        TimeUtils.formatConversationTime(DateTime(2026, 1, 5, 12, 0), now: now),
        '1月5日',
      );
    });

    test('跨年 → YYYY年M月D日', () {
      expect(
        TimeUtils.formatConversationTime(DateTime(2025, 12, 31, 12, 0), now: now),
        '2025年12月31日',
      );
    });

    test('未来时间（时钟偏差防翻转）→ HH:mm', () {
      expect(
        TimeUtils.formatConversationTime(DateTime(2026, 8, 26, 11, 30), now: now),
        '11:30',
      );
    });

    test('昨天 23:59 与今天 00:01 之间（差 2 分钟跨天）→ 昨天 不误判周X', () {
      // 旧实现 difference.inDays==2 会误进周X分支；日历日比较必须返回「昨天」
      expect(
        TimeUtils.formatConversationTime(
          DateTime(2026, 8, 25, 23, 59),
          now: DateTime(2026, 8, 26, 0, 1),
        ),
        '昨天',
      );
    });
  });

  group('TimeUtils.parseEpoch (CH7W-001 会话时间原始值解析)', () {
    test('毫秒时间戳 → DateTime', () {
      final dt = TimeUtils.parseEpoch(1785207600000);
      expect(dt, isNotNull);
      expect(dt!.millisecondsSinceEpoch, 1785207600000);
    });

    test('秒时间戳 → DateTime（×1000）', () {
      final dt = TimeUtils.parseEpoch(1785207600);
      expect(dt, isNotNull);
      expect(dt!.millisecondsSinceEpoch, 1785207600000);
    });

    test('ISO 字符串 → DateTime', () {
      final dt = TimeUtils.parseEpoch('2026-08-26T10:00:00.000');
      expect(dt, isNotNull);
      expect(dt!.year, 2026);
    });

    test('null / 非法字符串 → null', () {
      expect(TimeUtils.parseEpoch(null), isNull);
      expect(TimeUtils.parseEpoch('abc'), isNull);
    });
  });
}
