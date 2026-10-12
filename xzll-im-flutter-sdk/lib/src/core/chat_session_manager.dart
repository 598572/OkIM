import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';
import 'package:xzll_im_sdk/src/utils/logger.dart';

/// 聊天会话管理器
///
/// 用于管理当前打开的会话状态，自动处理上下文感知ACK
///
/// 使用示例：
/// ```dart
/// // 进入聊天窗口
/// final session = ChatSessionManager.open(
///   imClient: imClient,
///   chatId: '100-1-123-456',
/// );
///
/// // 退出聊天窗口
/// session.close();
/// ```
class ChatSessionManager {
  final XZLLIMClient _imClient;
  final String _chatId;
  bool _isClosed = false;

  ChatSessionManager._({
    required XZLLIMClient imClient,
    required String chatId,
  })  : _imClient = imClient,
        _chatId = chatId {
    // 自动设置当前打开的会话
    _imClient.setCurrentOpenChatId(_chatId);
    XZLLLogger.i('🔓 [ChatSessionManager] 打开会话: $_chatId');
  }

  /// 打开一个聊天会话
  ///
  /// 会自动设置当前打开的会话ID，SDK会根据此状态自动发送已读/未读ACK
  ///
  /// [imClient] IM客户端实例
  /// [chatId] 会话ID
  ///
  /// 返回一个[ChatSessionManager]实例，退出时调用[close]方法
  static ChatSessionManager open({
    required XZLLIMClient imClient,
    required String chatId,
  }) {
    return ChatSessionManager._(
      imClient: imClient,
      chatId: chatId,
    );
  }

  /// 关闭会话
  ///
  /// 会自动清空当前打开的会话ID
  void close() {
    if (_isClosed) {
      XZLLLogger.w('⚠️ [ChatSessionManager] 会话已关闭，跳过重复关闭');
      return;
    }

    _isClosed = true;
    _imClient.setCurrentOpenChatId('');
    XZLLLogger.i('🔒 [ChatSessionManager] 关闭会话: $_chatId');
  }

  /// 获取当前会话ID
  String get chatId => _chatId;

  /// 检查会话是否已关闭
  bool get isClosed => _isClosed;
}

/// 扩展方法：为XZLLIMClient添加便捷的会话管理
extension ChatSessionExtension on XZLLIMClient {
  /// 打开一个聊天会话
  ///
  /// 便捷方法，等同于[ChatSessionManager.open]
  ChatSessionManager openChatSession(String chatId) {
    return ChatSessionManager.open(
      imClient: this,
      chatId: chatId,
    );
  }
}
