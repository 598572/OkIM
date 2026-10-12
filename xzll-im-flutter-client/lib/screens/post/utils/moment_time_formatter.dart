/// 朋友圈时间格式化（微信规则，设计规格 §3.2，纯函数可单测）。
///
/// | 条件 | 显示 |
/// |---|---|
/// | <1 分钟 | 刚刚 |
/// | <60 分钟 | N 分钟前 |
/// | <24 小时 | N 小时前 |
/// | 昨天 | 昨天 HH:mm |
/// | 今年 | M月d日 HH:mm |
/// | 更早 | yyyy年M月d日 |
///
/// [formatMomentTime] 注入 [now] 便于测试；解析失败时返回原串（不丢信息）。
library;

import 'package:get/get.dart';

/// 解析服务端时间串：兼容秒/毫秒时间戳、ISO8601、`yyyy-MM-dd HH:mm:ss`。
/// 解析失败返回 null（由调用方降级为原样显示）。
DateTime? parseMomentTime(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final t = raw.trim();

  // 纯数字：秒时间戳（10 位）/ 毫秒时间戳（13 位）
  final numeric = int.tryParse(t);
  if (numeric != null) {
    if (numeric > 1000000000000) {
      return DateTime.fromMillisecondsSinceEpoch(numeric);
    }
    return DateTime.fromMillisecondsSinceEpoch(numeric * 1000);
  }

  // ISO8601（DateTime.parse 兼容 'yyyy-MM-ddTHH:mm:ss'、'yyyy-MM-dd HH:mm:ss' 等）
  final iso = DateTime.tryParse(t);
  if (iso != null) return iso;

  // 兜底：'yyyy-MM-dd HH:mm'（无秒）
  final m = RegExp(
    r'^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?',
  ).firstMatch(t);
  if (m != null) {
    return DateTime(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3]!),
      int.parse(m[4]!),
      int.parse(m[5]!),
      m[6] != null ? int.parse(m[6]!) : 0,
    );
  }
  return null;
}

/// 微信规则时间格式化。
///
/// [raw] 为空串返回空串（UI 层自行降级「刚刚」）；
/// 解析失败返回原串；[now] 缺省取当前时间。
String formatMomentTime(String? raw, {DateTime? now}) {
  if (raw == null || raw.isEmpty) return '';
  final time = parseMomentTime(raw);
  if (time == null) return raw;

  final base = now ?? DateTime.now();
  final diff = base.difference(time);

  // 未来时间（客户端时钟偏差）与 1 分钟内 → 刚刚
  if (diff.isNegative || diff.inSeconds < 60) return '刚刚'.tr;
  if (diff.inMinutes < 60) {
    return '@minutes分钟前'.trParams({'minutes': '${diff.inMinutes}'});
  }
  if (diff.inHours < 24) {
    return '@hours小时前'.trParams({'hours': '${diff.inHours}'});
  }

  // 昨天：自然日差 1 天（含跨年边界，如 1月1日 看 12月31日）
  final today = DateTime(base.year, base.month, base.day);
  final thatDay = DateTime(time.year, time.month, time.day);
  if (today.difference(thatDay).inDays == 1) {
    return '昨天 @time'.trParams(
        {'time': '${_two(time.hour)}:${_two(time.minute)}'});
  }

  if (base.year == time.year) {
    return '@month月@day日 @time'.trParams({
      'month': '${time.month}',
      'day': '${time.day}',
      'time': '${_two(time.hour)}:${_two(time.minute)}',
    });
  }
  return '@year年@month月@day日'.trParams({
    'year': '${time.year}',
    'month': '${time.month}',
    'day': '${time.day}',
  });
}

String _two(int v) => v.toString().padLeft(2, '0');
