/// 「当前会话」发送范围（照稿 renderStk 的 currentChat 语义）。
///
/// 表情商店从「我」页进入，跨页面给最近打开的会话发大表情：
/// ChatLogic onInit 注册发送回调、onClose 注销；表情商店点击时
/// 无注册会话 → toast 拦截（照稿「先打开一个会话，再来发送表情」）。
///
/// 实现为栈（而非单例单值）：嵌套聊天场景（聊天页 A → 群信息 → 发消息进 B）
/// 下 A 的 ChatLogic 未 onClose，B 关闭后应恢复 A 为当前会话，而不是整体置空。
class StickerScope {
  StickerScope._();

  static final List<({String chatId, Future<bool> Function(String) send})> _stack = [];

  /// 当前可发送的会话 chatId（无会话为 null）
  static String? get chatId => _stack.isEmpty ? null : _stack.last.chatId;

  /// ChatLogic 注册（进入聊天页时调用；重复 bind 同会话先移除旧条目）
  static void bind(String chatId, Future<bool> Function(String content) send) {
    _stack.removeWhere((e) => e.chatId == chatId);
    _stack.add((chatId: chatId, send: send));
  }

  /// ChatLogic 注销（聊天页关闭时调用；从栈移除，栈顶恢复为仍存活的会话）
  static void unbind(String chatId) {
    _stack.removeWhere((e) => e.chatId == chatId);
  }

  /// 是否有可发送的当前会话
  static bool get hasChat => _stack.isNotEmpty;

  /// 向当前会话发送文本（走 ChatLogic.sendTextMessage）；无会话返回 false
  static Future<bool> sendToCurrent(String content) async {
    if (_stack.isEmpty) return false;
    return _stack.last.send(content);
  }
}
