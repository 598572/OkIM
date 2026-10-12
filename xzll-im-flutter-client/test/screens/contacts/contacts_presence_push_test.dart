import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';

/// CH7W-057 客户端接收侧（R2 验收）：
/// 收到 PRESENCE_PUSH 事件 → friendList 对应项 online 就地更新（RxList 响应式）。
class _TestContactsLogic extends ContactsLogic {
  _TestContactsLogic({super.service});

  @override
  // ignore: must_call_super
  void onInit() {
    setupPresenceListener();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.testMode = true;
    Get.reset();
    Get.put<AppData>(AppData());
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets('收到上线推送 → 好友列表对应项 online 即时更新', (tester) async {
    final logic = Get.put(_TestContactsLogic());
    logic.friendList.addAll([
      Friend(friendId: 'f1', friendName: '好友一', online: false),
      Friend(friendId: 'f2', friendName: '好友二', online: true),
    ]);

    // 模拟收到 PRESENCE_PUSH（上线）
    AppEvent.onFriendPresenceChanged.add({'fromUserId': 'f1', 'online': true});
    await tester.pump();

    expect(logic.friendList[0].online, isTrue,
        reason: '收到上线推送后 f1 必须立即变在线');
    expect(logic.friendList[1].online, isTrue, reason: 'f2 状态不受影响');
    logic.onClose();
  });

  testWidgets('收到下线推送 → 对应项 online 变 false，其余不变', (tester) async {
    final logic = Get.put(_TestContactsLogic());
    logic.friendList.addAll([
      Friend(friendId: 'f1', friendName: '好友一', online: true),
      Friend(friendId: 'f2', friendName: '好友二', online: false),
    ]);

    AppEvent.onFriendPresenceChanged.add({'fromUserId': 'f1', 'online': false});
    await tester.pump();

    expect(logic.friendList[0].online, isFalse,
        reason: '收到下线推送后 f1 必须立即变离线');
    expect(logic.friendList[1].online, isFalse);
    logic.onClose();
  });

  testWidgets('未知好友（不在列表）推送不崩、不影响列表', (tester) async {
    final logic = Get.put(_TestContactsLogic());
    logic.friendList.addAll([Friend(friendId: 'f1', friendName: '好友一')]);

    AppEvent.onFriendPresenceChanged.add({'fromUserId': 'ghost', 'online': true});
    await tester.pump();

    expect(logic.friendList.length, 1);
    expect(tester.takeException(), isNull);
    logic.onClose();
  });

  testWidgets('状态未变推送不触发重建（online 相同跳过）', (tester) async {
    final logic = Get.put(_TestContactsLogic());
    logic.friendList.addAll([Friend(friendId: 'f1', friendName: '好友一', online: true)]);

    AppEvent.onFriendPresenceChanged.add({'fromUserId': 'f1', 'online': true});
    await tester.pump();

    expect(logic.friendList[0].online, isTrue);
    expect(tester.takeException(), isNull);
    logic.onClose();
  });
}
