import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_logic.dart';

/// 个人助手面板绑定：从聊天页路由参数取会话 ID。
class AssistantPanelBinding extends Bindings {
  @override
  void dependencies() {
    final args = Get.arguments as Map<String, dynamic>? ?? {};
    Get.put(AssistantPanelLogic(
      chatId: (args['chatId'] as String?) ?? '',
    ));
  }
}
