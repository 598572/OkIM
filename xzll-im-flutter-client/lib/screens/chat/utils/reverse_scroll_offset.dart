/// reverse ListView 目标偏移估算（index 0 位于底部）。
///
/// reverse ListView 的 offset 0 是列表底部（最新消息），向上翻历史 offset 增大；
/// 目标偏移必须从底部反向估算：`maxScrollExtent - index * itemHeight`。
/// 消息高度非等高时仍有偏差，此处只做可单测的估算，精确滚动留真机验证。
double estimateReverseOffset({
  required int index,
  required double maxScrollExtent,
  double itemHeight = 80.0,
}) {
  if (index < 0) return 0;
  return (maxScrollExtent - index * itemHeight).clamp(0.0, maxScrollExtent);
}
