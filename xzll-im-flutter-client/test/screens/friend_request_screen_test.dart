import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request_push_message.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/screens/friend_request_screen.dart';
import 'package:xzll_im_flutter_client/screens/home/home_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/fake_imsdk_manager.dart';

/// CH7W-029 新朋友页 500ms 清零 badge 竞态：initState 的 Future.delayed 无条件
/// 清零与推送监听竞态，500ms 窗口内新推送的 badge 被吞。
/// 修：清零移到列表首次加载完成后执行；进入后新推送的 badge 必须仍亮。
class _TestContactsLogic extends ContactsLogic {
  @override
  void onInit() {
    // 测试替身：跳过好友列表/未读数网络加载与事件订阅
  }
}

class _TestHomeLogic extends HomeLogic {
  @override
  void onInit() {
    // 测试替身：跳过 badge 加载与事件监听
  }
}

void main() {
  testWidgets('进入新朋友页后 500ms 窗口内新推送到达：badge 仍亮', (tester) async {
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'me', userName: '我');
    Get.put<IMSDKManager>(FakeIMSDKManager());
    Get.put<HomeLogic>(_TestHomeLogic());
    final contactsLogic = Get.put<ContactsLogic>(_TestContactsLogic());

    await tester.pumpWidget(const GetMaterialApp(home: FriendRequestScreen()));

    // 等首次列表加载完成（测试环境网络 400 → 失败态「网络连接失败」出现），
    // 每次 pump 只推进 10ms，整体仍在旧实现 500ms 清零定时器窗口内
    bool loadDone(String text) => find.text(text).evaluate().isNotEmpty;
    for (var i = 0;
        i < 20 && !loadDone('网络连接失败') && !loadDone('暂无收到的好友申请');
        i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(loadDone('网络连接失败') || loadDone('暂无收到的好友申请'), isTrue,
        reason: '首次列表加载应已完成（失败态或空态出现）');

    // 模拟：ContactsLogic 收到新推送已 +1，页面同时收到推送触发列表刷新
    contactsLogic.unreadFriendRequestCount.value = 1;
    AppEvent.onFriendRequestPush.add(FriendRequestPushMessage(
      pushType: 1,
      requestId: 'r1',
      fromUserId: 'u9',
      toUserId: 'me',
      status: 0,
      createTime: DateTime.now(),
      pushContent: '新好友申请',
    ));
    await tester.pump(const Duration(milliseconds: 10)); // 推送触发的刷新完成
    // 越过旧实现 500ms 无条件清零时刻：新推送的 badge 必须仍亮
    await tester.pump(const Duration(milliseconds: 600));

    expect(contactsLogic.unreadFriendRequestCount.value, 1,
        reason: '进入页面后新到达的申请 badge 不得被 500ms 定时清零吞掉');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    Get.reset();
  });
}
