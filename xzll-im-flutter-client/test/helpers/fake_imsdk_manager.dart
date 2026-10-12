import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

/// 测试用 IMSDKManager：只记录 disconnect 调用次数，不真正触碰 SDK/WS。
///
/// 用于钉「登出/令牌失效路径必须调用 disconnect」的回归，
/// 以及 PP-139 的「首屏本地会话兜底」（[localConversations] 可注入）。
class FakeIMSDKManager extends IMSDKManager {
  int disconnectCalls = 0;

  /// PP-139：模拟本地会话库内容
  List<Conversation> localConversations = const [];

  @override
  void disconnect() {
    disconnectCalls++;
  }

  @override
  Future<List<Conversation>> getLocalConversations() async =>
      localConversations;
}
