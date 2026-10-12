import 'dart:ui' show Size;

/// 媒体消息（图片/视频）展示尺寸策略（纯函数，单测覆盖）。
///
/// CH7W-040：图片/视频不再固定 200×200 方形裁切，按原始宽高比等比缩放：
/// - 长边封顶 [maxSide]（240），短边保底 [minSide]（80，极小图放大到可读）；
/// - 无宽高信息时兜底 [fallback]×[fallback] 方图（与历史渲染一致）。
class MediaMessageSize {
  MediaMessageSize._();

  /// 长边上限
  static const double maxSide = 240;

  /// 短边下限
  static const double minSide = 80;

  /// 无宽高信息时的兜底边长
  static const double fallback = 200;

  /// 按原始宽高比等比缩放。
  ///
  /// [width]/[height] 为 null 或非正数视为无信息 → 兜底方图。
  static Size scaleForDisplay({int? width, int? height}) {
    final w = width ?? 0;
    final h = height ?? 0;
    if (w <= 0 || h <= 0) return const Size(fallback, fallback);

    var displayW = w.toDouble();
    var displayH = h.toDouble();
    // 1. 长边封顶
    if (displayW >= displayH) {
      if (displayW > maxSide) {
        displayH = displayH * maxSide / displayW;
        displayW = maxSide;
      }
    } else {
      if (displayH > maxSide) {
        displayW = displayW * maxSide / displayH;
        displayH = maxSide;
      }
    }
    // 2. 短边保底（极小图放大到可见）
    if (displayW < displayH) {
      if (displayW < minSide) {
        displayH = displayH * minSide / displayW;
        displayW = minSide;
      }
    } else {
      if (displayH < minSide) {
        displayW = displayW * minSide / displayH;
        displayH = minSide;
      }
    }
    // 3. 保底后长边可能超限（极端比例），再复核一次封顶
    if (displayW >= displayH) {
      if (displayW > maxSide) {
        displayH = displayH * maxSide / displayW;
        displayW = maxSide;
      }
    } else {
      if (displayH > maxSide) {
        displayW = displayW * maxSide / displayH;
        displayH = maxSide;
      }
    }
    return Size(displayW.roundToDouble(), displayH.roundToDouble());
  }
}
