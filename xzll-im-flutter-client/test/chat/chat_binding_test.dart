import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_binding.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';
import '../helpers/fake_imsdk_manager.dart';

/// 走查7轮收尾：搜索/收藏跳转「时好时坏」根因1——
/// Get.lazyPut 在旧实例存活时复用（pop 退出动画 ~300ms 窗口 / 栈下复用），
/// 复用则 onInit 不重跑、新路由的 jumpToMsgId 永不消费 → 打开的是旧会话。
/// ChatBinding 必须每次 push 强制重建实例。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ChatLogic 无参构造会 Get.find<IMSDKManager>()/AppData（chat_logic.dart:57），
  // 先注册再测 binding 的删除/重建行为。用 FakeIMSDKManager（真实继承）
  // 而非 mocktail Mock：Get.put 会触发 GetxService 的 onStart 生命周期，
  // Mock 未 stub 的方法返回 null → InternalFinalCallback 类型炸。
  setUp(() {
    Get.testMode = true;
    // ChatLogic.onInit 读 Get.arguments as Conversation（chat_logic.dart:298），
    // Get.put 触发生命周期时必须已就位（Get.arguments 无 setter，
    // 直接写底层 routing.args）
    Get.routing.args = c2cConversation();
    Get.put<IMSDKManager>(FakeIMSDKManager());
    Get.put<AppData>(AppData());
  });
  tearDown(() => Get.reset());

  test('ChatBinding 强制重建：残留实例被删除并创建新实例', () {
    final stale = ChatLogic();
    Get.put(stale);
    expect(Get.isRegistered<ChatLogic>(), isTrue);

    ChatBinding().dependencies();

    final fresh = Get.find<ChatLogic>();
    expect(
      identical(stale, fresh),
      isFalse,
      reason: 'push 时残留实例必须被重建，否则 onInit 不重跑、jumpToMsgId 不消费',
    );
  });

  test('ChatBinding 幂等：每次 dependencies 都产出新实例（不残留）', () {
    ChatBinding().dependencies();
    final first = Get.find<ChatLogic>();
    ChatBinding().dependencies();
    final second = Get.find<ChatLogic>();

    expect(identical(first, second), isFalse);
    expect(Get.isRegistered<ChatLogic>(), isTrue);
  });
}
