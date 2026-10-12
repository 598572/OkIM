// 时间工具类
import 'package:get/get.dart';

class TimeUtils {
  // 解析服务端时间字段（群信息 updateTime 等）。
  // 服务端 Date 序列化格式随配置可能是毫秒时间戳（int）或字符串
  // （ISO 8601 / MySQL 空格分隔），统一兜底；解析失败返回 null。
  static DateTime? parseServerDateTime(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
    if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty) return null;
      final iso = s.contains('T') ? s : s.replaceFirst(' ', 'T');
      return DateTime.tryParse(iso);
    }
    return null;
  }

  // 格式化时间显示
  static String formatTime(DateTime time) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }

  // 格式化日期时间显示
  static String formatDateTime(DateTime dateTime) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final targetDate = DateTime(dateTime.year, dateTime.month, dateTime.day);

    if (targetDate == today) {
      // 今天：显示时间
      return '今天 @time'.trParams({'time': formatTime(dateTime)});
    } else if (targetDate == yesterday) {
      // 昨天：显示昨天 + 时间
      return '昨天 @time'.trParams({'time': formatTime(dateTime)});
    } else if (now.difference(dateTime).inDays < 7) {
      // 一周内：显示星期几 + 时间
      return '${_getWeekday(dateTime.weekday)} ${formatTime(dateTime)}';
    } else if (dateTime.year == now.year) {
      // 今年：显示月日 + 时间
      return '@m月@d日 @time'.trParams({
        'm': '${dateTime.month}',
        'd': '${dateTime.day}',
        'time': formatTime(dateTime),
      });
    } else {
      // 其他：显示完整日期 + 时间
      return '@y年@m月@d日 @time'.trParams({
        'y': '${dateTime.year}',
        'm': '${dateTime.month}',
        'd': '${dateTime.day}',
        'time': formatTime(dateTime),
      });
    }
  }

  // 格式化日期显示（不包含时间）
  static String formatDate(DateTime dateTime) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final targetDate = DateTime(dateTime.year, dateTime.month, dateTime.day);

    if (targetDate == today) {
      return '今天'.tr;
    } else if (targetDate == yesterday) {
      return '昨天'.tr;
    } else if (now.difference(dateTime).inDays < 7) {
      return _getWeekday(dateTime.weekday);
    } else if (dateTime.year == now.year) {
      return '@m月@d日'.trParams({'m': '${dateTime.month}', 'd': '${dateTime.day}'});
    } else {
      return '@y年@m月@d日'.trParams({
        'y': '${dateTime.year}',
        'm': '${dateTime.month}',
        'd': '${dateTime.day}',
      });
    }
  }

  // 格式化相对时间（如：刚刚、5分钟前、2小时前）
  static String formatRelativeTime(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inSeconds < 60) {
      return '刚刚'.tr;
    } else if (difference.inMinutes < 60) {
      return '@n分钟前'.trParams({'n': '${difference.inMinutes}'});
    } else if (difference.inHours < 24) {
      return '@n小时前'.trParams({'n': '${difference.inHours}'});
    } else if (difference.inDays < 7) {
      return '@n天前'.trParams({'n': '${difference.inDays}'});
    } else {
      return formatDate(dateTime);
    }
  }

  // 获取星期几的中文
  static String _getWeekday(int weekday) {
    switch (weekday) {
      case 1:
        return '周一'.tr;
      case 2:
        return '周二'.tr;
      case 3:
        return '周三'.tr;
      case 4:
        return '周四'.tr;
      case 5:
        return '周五'.tr;
      case 6:
        return '周六'.tr;
      case 7:
        return '周日'.tr;
      default:
        return '';
    }
  }

  // 检查是否为今天
  static bool isToday(DateTime dateTime) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final targetDate = DateTime(dateTime.year, dateTime.month, dateTime.day);
    return targetDate == today;
  }

  // 检查是否为昨天
  static bool isYesterday(DateTime dateTime) {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 1));
    final targetDate = DateTime(dateTime.year, dateTime.month, dateTime.day);
    return targetDate == yesterday;
  }

  // ==================== 会话列表时间（CH7W-001 展示层统一） ====================

  /// 解析会话时间原始值（毫秒时间戳 / 秒时间戳 / ISO 字符串），失败返回 null。
  /// 服务端 lastMsgTime 与 push 路径时间单位的唯一解析口，秒/毫秒自适应。
  static DateTime? parseEpoch(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) {
      return raw > 1000000000000
          ? DateTime.fromMillisecondsSinceEpoch(raw)
          : DateTime.fromMillisecondsSinceEpoch(raw * 1000);
    }
    if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty) return null;
      final n = int.tryParse(s);
      if (n != null) {
        return n > 1000000000000
            ? DateTime.fromMillisecondsSinceEpoch(n)
            : DateTime.fromMillisecondsSinceEpoch(n * 1000);
      }
      return DateTime.tryParse(s);
    }
    return null;
  }

  /// 会话列表时间统一格式化（纯函数，[now] 可注入便于单测）：
  /// 今天 → HH:mm；昨天 → 「昨天」；2~6 天前 → 「周X」（与搜索/收藏页「周一」写法统一）；
  /// 同年 → 「M月D日」；跨年 → 「YYYY年M月D日」。未来时间（时钟偏差）按今天兜底。
  /// 基于日历日差比较（旧实现 difference.inDays 在 23:59→00:01 跨天时会误判周X）。
  static String formatConversationTime(DateTime time, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final target = DateTime(time.year, time.month, time.day);
    final dayDiff = today.difference(target).inDays;
    if (dayDiff <= 0) {
      return formatTime(time);
    } else if (dayDiff == 1) {
      return '昨天'.tr;
    } else if (dayDiff < 7) {
      return _getWeekday(time.weekday);
    } else if (time.year == ref.year) {
      return '@m月@d日'.trParams({'m': '${time.month}', 'd': '${time.day}'});
    } else {
      return '@y年@m月@d日'.trParams({
        'y': '${time.year}',
        'm': '${time.month}',
        'd': '${time.day}',
      });
    }
  }
}
