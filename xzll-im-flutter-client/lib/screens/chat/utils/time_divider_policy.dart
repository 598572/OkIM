import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';

/// 时间分割线策略（纯函数，单测覆盖）。
///
/// 照稿 .ok-msg-divider：相邻消息间隔超过 5 分钟（或跨天）时在两条消息
/// 之间插入一条居中的灰色时间分割线（文案走 MessageTimeFormatter.format）。
class TimeDividerPolicy {
  TimeDividerPolicy._();

  static const _gap = Duration(minutes: 5);

  /// 是否需要在 [prev]（时间更早）与 [current] 之间显示时间分割线。
  ///
  /// [prev] 为 null（当前是列表中最早的一条）时不显示。
  static bool shouldShowDivider(ChatMessage? prev, ChatMessage current) {
    if (prev == null) return false;
    return current.timestamp.difference(prev.timestamp) > _gap ||
        _differentDay(prev.timestamp, current.timestamp);
  }

  static bool _differentDay(DateTime a, DateTime b) =>
      a.year != b.year || a.month != b.month || a.day != b.day;
}
