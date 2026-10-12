/// 附近的人活跃时间文案（纯函数，注入 [now] 便于单测）。
///
/// 语义（微信式「x 分钟前」）：
/// - null → null（不显示）；
/// - < 1 分钟 → 「刚刚」；
/// - < 60 分钟 → 「x 分钟前」；
/// - < 24 小时 → 「x 小时前」；
/// - 否则 → 「x 天前」。
String? relativeActiveTime(DateTime? activeAt, DateTime now) {
  if (activeAt == null) return null;
  final diff = now.difference(activeAt);
  if (diff.isNegative) return '刚刚';
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  return '${diff.inDays} 天前';
}
