/// 历史消息接口响应解析工具。
library;

/// 从历史接口响应的 `data` 中取消息列表。
///
/// 服务端实际返回 `data.messages`（与 C2C 一致），旧代码只认 `data.data`，
/// 导致群历史永远解析出空列表、readCount 永远为空。这里兼容两种结构。
List<dynamic>? historyMessagesFromData(Map<String, dynamic>? data) {
  if (data == null) return null;
  final direct = data['data'];
  if (direct is List) return direct;
  final messages = data['messages'];
  if (messages is List) return messages;
  return null;
}

/// 从单条历史消息 JSON 里取展示内容。
///
/// 服务端历史响应实际返回 `msgContent`（与 C2C 一致），旧代码只读 `content`，
/// 导致群历史消息内容永远为空（合并后出现「空气泡」）。
String historyMessageContent(Map<String, dynamic> msgJson) {
  final direct = msgJson['content'];
  if (direct is String && direct.isNotEmpty) return direct;
  final server = msgJson['msgContent'];
  if (server is String) return server;
  return '';
}

/// 构造群历史请求的 query 参数。
///
/// `reverse` 必须显式下发：服务端把「缺省 reverse」当成 true（拉更旧方向），
/// 客户端传 false 时若省略参数，增量同步会永远拉到空。
/// `includeAnchor`：跳转定位场景把 lastMsgId 指向的锚点消息补进本页
/// （分页游标默认排除锚点本身，客户端无锚点副本时目标永远缺位）。
Map<String, String> groupHistoryQueryParams({
  required String chatId,
  String? lastMsgId,
  required int pageSize,
  required bool reverse,
  bool includeAnchor = false,
}) {
  final params = <String, String>{
    'chatId': chatId,
    'pageSize': pageSize.toString(),
    'reverse': reverse.toString(),
    if (includeAnchor) 'includeAnchor': 'true',
  };
  if (lastMsgId != null && lastMsgId.isNotEmpty) {
    params['lastMsgId'] = lastMsgId;
  }
  return params;
}
