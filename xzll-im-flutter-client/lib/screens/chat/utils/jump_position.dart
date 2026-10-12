import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_merger.dart';

/// 跳转定位工具（走查7轮收尾：搜索/收藏跳转「时好时坏」）。
/// 纯逻辑零 GetX/IO 依赖，便于单测。

/// 轮询等待条件成立（默认 16ms 间隔 / 2s 超时）。
///
/// 用途：jumpToMessage 滚动定位时，lazy ListView 只 build 视口附近的
/// 消息——目标消息的 GlobalKey.currentContext 在 build 前为 null。
/// animateTo 到估算位置后必须轮询等待目标被 build，再 ensureVisible
/// 精确居中；否则估算误差 > cacheExtent 时目标永不 build，定位静默失败。
Future<bool> waitUntil({
  required bool Function() test,
  Duration timeout = const Duration(seconds: 2),
  Duration interval = const Duration(milliseconds: 16),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future.delayed(interval);
  }
  return true;
}

/// 跳转失败文案：网络失败 ≠ 消息已删除（原实现把锚点拉取异常误报为
/// 「原消息可能已删除」，用户被误导且无重试）。
String jumpFailureMessage({required bool fetchFailed}) {
  return fetchFailed ? '网络异常，定位失败'.tr : '原消息可能已删除'.tr;
}

/// replace:true 整批替换时把锚点消息（跳转目标副本）重新并入，
/// 防止离线同步/通话返回的重载把已合并的锚点冲掉（根因4）。
/// 非 replace 或保护行为空时等价于普通合并。
List<ChatMessage> mergeWithProtectedRow(
  List<ChatMessage> current,
  List<ChatMessage> incoming, {
  ChatMessage? protectedRow,
  required bool replace,
}) {
  if (!replace || protectedRow == null) {
    return MessageMerger.mergeIntoList(current, incoming, replace: replace);
  }
  return MessageMerger.mergeIntoList(current, [
    ...incoming,
    protectedRow,
  ], replace: true);
}
