/// 跳转定位迭代逼近：用「已 build 消息的实测 offset」重估目标位置。
///
/// 背景：reverse ListView + lazy build 下，初始估算（固定行高 80px）在
/// 图片/长文会话严重失准，maxScrollExtent 本身也是随布局推进的估算值，
/// 目标消息可能落在视口外数屏 → 永远不被 build（key.currentContext==null）。
///
/// 思路：滚动停下后总有若干消息已被 build 且可测出真实 offset
/// （RenderAbstractViewport.getOffsetToReveal）。取「视觉序」最大的两个
/// 测量点做线性拟合求实测平均行高，外推目标视觉序的 offset；
/// 每轮滚动暴露更多 children，拟合更准，最多数轮收敛。
double refineTargetOffset({
  required int targetVisualIndex,
  required Map<int, double> measuredOffsets,
  required double maxScrollExtent,
  required double fallbackItemHeight,
}) {
  if (measuredOffsets.isEmpty) return maxScrollExtent;
  // 单点：退化为平均行高外推（从 0=底部反推）
  if (measuredOffsets.length == 1) {
    final e = measuredOffsets.entries.single;
    final h = e.key > 0 ? e.value / e.key : fallbackItemHeight;
    return (targetVisualIndex * h).clamp(0.0, maxScrollExtent);
  }
  // 取视觉序最大的两点做拟合（最靠近目标方向、且离视口顶最近）
  final sorted = measuredOffsets.entries.toList()
    ..sort((a, b) => b.key.compareTo(a.key));
  final a = sorted[0];
  final b = sorted[1];
  final dIndex = (a.key - b.key).abs();
  final slope = dIndex > 0
      ? (a.value - b.value).abs() / dIndex
      : fallbackItemHeight;
  final base = sorted.reduce((m, n) => m.key > n.key ? m : n);
  return (base.value + (targetVisualIndex - base.key) * slope).clamp(
    0.0,
    maxScrollExtent,
  );
}
