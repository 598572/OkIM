/// 会话列表时间统一格式化（CH7W-001）。
///
/// 背景：push 路径曾直接存「HH:mm」截断、服务端加载路径预格式化
/// 「昨天/星期X」、搜索/收藏页又用「周一」——三套并存。现在
/// Conversation.timestamp 统一存原始值（毫秒字符串，服务端 lastMsgTime
/// 与客户端 message.timestamp.millisecondsSinceEpoch 同源），展示层
/// 统一走本函数。
///
/// 兼容：旧本地数据（SQLite 会话表里的 HH:mm 或「昨天」等）解析失败时
/// 原样返回，不崩。
library;

/// 会话时间展示：今天 HH:mm / 昨天 / 周X（与搜索/收藏一致）/ M月D日 / yyyy年M月D日。
String formatConversationTime(String raw) {
  final dateTime = _parseMillis(raw);
  if (dateTime == null) return raw; // 旧格式数据原样展示
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(dateTime.year, dateTime.month, dateTime.day);
  final diffDays = today.difference(day).inDays;

  if (diffDays == 0) {
    return '${dateTime.hour.toString().padLeft(2, '0')}:'
        '${dateTime.minute.toString().padLeft(2, '0')}';
  }
  // 复核-P2：未来时间戳（时钟偏差/推送超前）按今天 HH:mm 兜底，与 time_utils 一致
  if (diffDays < 0) {
    return '${dateTime.hour.toString().padLeft(2, '0')}:'
        '${dateTime.minute.toString().padLeft(2, '0')}';
  }
  if (diffDays == 1) return '昨天';
  if (diffDays < 7 && diffDays > 0) {
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return weekdays[dateTime.weekday - 1];
  }
  if (dateTime.year == now.year) {
    return '${dateTime.month}月${dateTime.day}日';
  }
  return '${dateTime.year}年${dateTime.month}月${dateTime.day}日';
}

DateTime? _parseMillis(String raw) {
  var millis = int.tryParse(raw);
  if (millis == null) return null;
  if (millis <= 0) return null;
  // 兼容秒级值（走查反馈：本地会话表 SDK 写入路径是秒
  // （insertOrUpdateConversation now ~/ 1000），首帧本地渲染曾原样显示
  // 「1791528748」数字串。2000-2100 年的秒值恒 < 1e11，毫秒值恒 > 1e11）
  if (millis < 100000000000) {
    millis = millis * 1000;
  }
  final dt = DateTime.fromMillisecondsSinceEpoch(millis);
  // 明显非法（毫秒值超出合理年份范围）视为不可解析
  if (dt.year < 2000 || dt.year > 2100) return null;
  return dt;
}
