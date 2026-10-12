import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_time_formatter.dart';

/// MessageTimeFormatter 单测（fix-client-ui-quality：从 chat_logic 抽出，
/// 关键改动是 [format] 接受可注入 [now]，钉住 5 个时间分支）。
///
/// 注意：分支判定基于 `Duration.inDays`（绝对时长取整），不是日历日。
/// 测试用固定 now=2026-08-07 12:00（周五）排除 DateTime.now() 不确定性，
/// 并用足够余量避免 1h 时区/DST 抖动跨分支。
void main() {
  // 固定 now = 2026-08-07 12:00（周五）。
  final now = DateTime(2026, 8, 7, 12, 0);

  group('format', () {
    test('TF1: 今天 → HH:mm', () {
      // 同日 09:05，差 2h55m → inDays=0
      final dt = DateTime(2026, 8, 7, 9, 5);
      expect(MessageTimeFormatter.format(dt, now: now), '09:05');
    });

    test('TF2: 昨天 → 昨天', () {
      // 差 25h → inDays=1（用 25h 而非恰好 24h，留时区余量）
      final dt = DateTime(2026, 8, 6, 11, 0);
      expect(MessageTimeFormatter.format(dt, now: now), '昨天');
    });

    test('TF3: 本周其它 → 星期X', () {
      // 差 3 天（inDays=3 ∈ [2,6]）；2026-08-04 是周二
      final dt = DateTime(2026, 8, 4, 12, 0);
      expect(dt.weekday, DateTime.tuesday); // 自检 weekday 推导
      expect(MessageTimeFormatter.format(dt, now: now), '星期二');
    });

    test('TF4: 今年更早 → M月D日', () {
      // 差 37 天（inDays=37 ≥ 7），同年 → M月D日
      final dt = DateTime(2026, 7, 1, 12, 0);
      expect(MessageTimeFormatter.format(dt, now: now), '7月1日');
    });

    test('TF5: 跨年 → Y年M月D日', () {
      final dt = DateTime(2025, 12, 31, 12, 0);
      expect(MessageTimeFormatter.format(dt, now: now), '2025年12月31日');
    });
  });
}
