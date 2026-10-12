import 'package:get/get.dart';

/// 会话内消息时间显示格式化（纯函数，零依赖）。
///
/// fix-client-ui-quality：从 chat_logic 的 _formatMessageTime 抽出。关键改动：
/// [format] 接受可选 [now] 参数（默认 DateTime.now()），测试可注入固定时间，
/// 钉住"今天/昨天/星期/月日/年月日"5 个分支（此前零覆盖且不可测）。
class MessageTimeFormatter {
  MessageTimeFormatter._();

  /// 会话内消息时间显示：
  /// - 今天 → HH:mm
  /// - 昨天 → 昨天
  /// - 本周其它 → 星期X
  /// - 今年更早 → M月D日
  /// - 跨年 → Y年M月D日
  static String format(DateTime dateTime, {DateTime? now}) {
    final reference = now ?? DateTime.now();
    final difference = reference.difference(dateTime);

    if (difference.inDays == 0) {
      return '${dateTime.hour.toString().padLeft(2, '0')}:'
          '${dateTime.minute.toString().padLeft(2, '0')}';
    } else if (difference.inDays == 1) {
      return '昨天'.tr;
    } else if (difference.inDays < 7) {
      const weekdayKeys = [
        '星期一',
        '星期二',
        '星期三',
        '星期四',
        '星期五',
        '星期六',
        '星期日',
      ];
      return weekdayKeys[dateTime.weekday - 1].tr;
    } else if (dateTime.year == reference.year) {
      return '@m月@d日'.trParams({
        'm': '${dateTime.month}',
        'd': '${dateTime.day}',
      });
    } else {
      return '@y年@m月@d日'.trParams({
        'y': '${dateTime.year}',
        'm': '${dateTime.month}',
        'd': '${dateTime.day}',
      });
    }
  }
}
