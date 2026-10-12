import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_time.dart';

void main() {
  final now = DateTime(2026, 8, 25, 12, 0, 0);

  group('relativeActiveTime', () {
    test('null 不显示', () {
      expect(relativeActiveTime(null, now), isNull);
    });

    test('未来时间兜底「刚刚」', () {
      expect(
        relativeActiveTime(now.add(const Duration(minutes: 1)), now),
        '刚刚',
      );
    });

    test('30 秒前 → 刚刚', () {
      expect(
        relativeActiveTime(now.subtract(const Duration(seconds: 30)), now),
        '刚刚',
      );
    });

    test('5 分钟前 → x 分钟前', () {
      expect(
        relativeActiveTime(now.subtract(const Duration(minutes: 5)), now),
        '5 分钟前',
      );
    });

    test('59 分钟前 → x 分钟前', () {
      expect(
        relativeActiveTime(now.subtract(const Duration(minutes: 59)), now),
        '59 分钟前',
      );
    });

    test('3 小时前 → x 小时前', () {
      expect(
        relativeActiveTime(now.subtract(const Duration(hours: 3)), now),
        '3 小时前',
      );
    });

    test('23 小时前 → x 小时前', () {
      expect(
        relativeActiveTime(now.subtract(const Duration(hours: 23)), now),
        '23 小时前',
      );
    });

    test('2 天前 → x 天前', () {
      expect(
        relativeActiveTime(now.subtract(const Duration(days: 2)), now),
        '2 天前',
      );
    });
  });
}
