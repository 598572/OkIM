import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/time_utils.dart';

/// TimeUtils.parseServerDateTime 单测（分片 4：群公告页展示服务端时间）。
///
/// 服务端 Date 字段序列化格式随 Jackson 配置可能为毫秒时间戳（int）或
/// 字符串（ISO / MySQL 空格分隔），解析函数必须两种都兜住。
void main() {
  group('TimeUtils.parseServerDateTime', () {
    test('毫秒时间戳（int）解析', () {
      final t = DateTime(2026, 8, 1, 12, 30);
      expect(TimeUtils.parseServerDateTime(t.millisecondsSinceEpoch), t);
    });

    test('ISO 8601 字符串解析', () {
      expect(
        TimeUtils.parseServerDateTime('2026-08-01T12:30:00'),
        DateTime(2026, 8, 1, 12, 30),
      );
    });

    test('空格分隔字符串解析（MySQL 风格）', () {
      expect(
        TimeUtils.parseServerDateTime('2026-08-01 12:30:00'),
        DateTime(2026, 8, 1, 12, 30),
      );
    });

    test('null 返回 null', () {
      expect(TimeUtils.parseServerDateTime(null), isNull);
    });

    test('空串/纯空格/非法串返回 null', () {
      expect(TimeUtils.parseServerDateTime(''), isNull);
      expect(TimeUtils.parseServerDateTime('   '), isNull);
      expect(TimeUtils.parseServerDateTime('not-a-date'), isNull);
    });
  });
}
