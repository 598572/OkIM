import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/post/utils/moment_time_formatter.dart';

/// 朋友圈时间格式化（微信规则 §3.2）：6 分支 + 边界 + 解析兼容。
void main() {
  // 固定「现在」：2026-08-24 10:00:00（周一）
  final now = DateTime(2026, 8, 24, 10, 0, 0);

  group('formatMomentTime 六分支', () {
    test('<1 分钟 → 刚刚（含 0 秒/59 秒边界）', () {
      expect(formatMomentTime('2026-08-24 09:59:59', now: now), '刚刚');
      expect(formatMomentTime('2026-08-24 10:00:00', now: now), '刚刚');
      // 未来时间（时钟偏差）也按刚刚
      expect(formatMomentTime('2026-08-24 10:00:30', now: now), '刚刚');
    });

    test('<60 分钟 → N分钟前（59 分钟边界）', () {
      expect(formatMomentTime('2026-08-24 09:01:00', now: now), '59分钟前');
      expect(formatMomentTime('2026-08-24 09:59:59', now: now), '刚刚');
      expect(formatMomentTime('2026-08-24 09:00:01', now: now), '59分钟前');
      // 恰 60 分钟 → 进位 1小时前
      expect(formatMomentTime('2026-08-24 09:00:00', now: now), '1小时前');
    });

    test('<24 小时 → N小时前（23 小时边界）', () {
      expect(formatMomentTime('2026-08-24 08:00:00', now: now), '2小时前');
      expect(formatMomentTime('2026-08-23 11:00:00', now: now), '23小时前');
      // 恰 24 小时 → 进入昨天分支
      expect(formatMomentTime('2026-08-23 10:00:00', now: now), '昨天 10:00');
    });

    test('昨天 → 昨天 HH:mm（含补零）', () {
      expect(formatMomentTime('2026-08-23 09:05:00', now: now), '昨天 09:05');
      expect(formatMomentTime('2026-08-23 00:00:00', now: now), '昨天 00:00');
      expect(formatMomentTime('2026-08-23 09:59:59', now: now), '昨天 09:59');
      // 昨天的 23:59 距现在仅 10 小时 → 按规格表先落「N小时前」
      expect(formatMomentTime('2026-08-23 23:59:59', now: now), '10小时前');
      // 前天的自然日差为 2 → 今年格式
      expect(formatMomentTime('2026-08-22 10:00:00', now: now), '8月22日 10:00');
    });

    test('今年 → M月d日 HH:mm', () {
      expect(formatMomentTime('2026-08-20 09:00:00', now: now), '8月20日 09:00');
      expect(formatMomentTime('2026-01-01 00:00:00', now: now), '1月1日 00:00');
      // 今年 1 月 1 日看去年 12 月 31 日：
      // 时间差 <24h 按规格表先落「N小时前」；≥24h 才落「昨天」
      expect(
        formatMomentTime('2025-12-31 23:00:00', now: DateTime(2026, 1, 1, 10)),
        '11小时前',
      );
      expect(
        formatMomentTime('2025-12-31 09:00:00', now: DateTime(2026, 1, 1, 10)),
        '昨天 09:00',
      );
    });

    test('更早（跨年）→ yyyy年M月d日（不带时间）', () {
      expect(formatMomentTime('2025-12-31 10:00:00', now: now), '2025年12月31日');
      expect(formatMomentTime('2024-06-15 08:30:00', now: now), '2024年6月15日');
    });
  });

  group('边界与异常', () {
    test('空串 → 空串（UI 层降级「刚刚」）', () {
      expect(formatMomentTime(''), '');
      expect(formatMomentTime(null), '');
    });

    test('解析失败 → 返回原串（不丢信息）', () {
      expect(formatMomentTime('2 小时前'), '2 小时前');
      expect(formatMomentTime('刚刚'), '刚刚');
      expect(formatMomentTime('abc'), 'abc');
    });
  });

  group('parseMomentTime 兼容格式', () {
    test('秒时间戳（10 位）', () {
      final t = parseMomentTime('1787536800');
      expect(t, DateTime.fromMillisecondsSinceEpoch(1787536800 * 1000));
    });

    test('毫秒时间戳（13 位）', () {
      final t = parseMomentTime('1787536800000');
      expect(t, DateTime.fromMillisecondsSinceEpoch(1787536800000));
    });

    test('ISO8601', () {
      expect(parseMomentTime('2026-08-24T09:00:00'),
          DateTime(2026, 8, 24, 9, 0, 0));
      expect(parseMomentTime('2026-08-24 09:00:00'),
          DateTime(2026, 8, 24, 9, 0, 0));
    });

    test('无秒的 yyyy-MM-dd HH:mm', () {
      expect(parseMomentTime('2026-08-24 09:05'),
          DateTime(2026, 8, 24, 9, 5, 0));
    });

    test('无法解析 → null', () {
      expect(parseMomentTime(''), isNull);
      expect(parseMomentTime('昨天 09:00'), isNull);
      expect(parseMomentTime(null), isNull);
    });
  });
}
