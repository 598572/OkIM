import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';

class ChatBinding extends Bindings {
  @override
  void dependencies() {
    // 每次 push 强制重建：Get.lazyPut 在旧实例存活时复用——pop 退出动画
    // (~300ms) 窗口内旧实例未销毁、或栈下已有 chat 路由时再 push，都会复用
    // 旧实例 → onInit 不重跑 → 新路由的 jumpToMsgId 永不消费（搜索/收藏
    // 跳转「有时打开的是旧会话」根因）。force:true 一并清掉残留。
    if (Get.isRegistered<ChatLogic>()) {
      Get.delete<ChatLogic>(force: true);
    }
    Get.lazyPut(() => ChatLogic());
  }
}
