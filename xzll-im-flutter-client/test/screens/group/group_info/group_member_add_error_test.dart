import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_logic.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_view.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../../helpers/fake_imsdk_manager.dart';

/// CH7W-033 群成员上限提示缺失：原统一「添加群成员失败」无信息量。
/// 修：透传服务端 message；含上限/limit/已满 时映射为「群成员已达上限」。
typedef AddMembersApi = Future<({int count, String message})> Function({
  required String groupId,
  required List<String> memberIds,
});

class _AddMemberFakeLogic extends GroupInfoLogic {
  _AddMemberFakeLogic({required AddMembersApi addGroupMembersApi})
      : super(addGroupMembersApi: addGroupMembersApi);

  @override
  void onInit() {
    conversation = Conversation(
      name: '测试群',
      headImage: '',
      lastMessage: '',
      timestamp: '',
      userId: 'me',
      unreadCount: 0,
      chatType: 2,
      chatId: '100-2-g1',
      groupId: 'g1',
      groupName: '测试群',
    );
    groupId = 'g1';
    currentUserId = 'me';
    isOwner.value = true;
    isAdmin.value = true;
    groupInfo.value = {'groupId': 'g1', 'groupName': '测试群'};
  }
}

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
    Get.put(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
  });

  tearDown(() => Get.reset());

  group('groupMemberAddErrorText 文案映射', () {
    test('服务端 message 含「上限」→ 映射「群成员已达上限」', () {
      expect(groupMemberAddErrorText('群成员数量已达上限'), '群成员已达上限');
    });

    test('服务端 message 含「已满」→ 映射「群成员已达上限」', () {
      expect(groupMemberAddErrorText('群成员已满，无法添加'), '群成员已达上限');
    });

    test('服务端 message 含 limit → 映射「群成员已达上限」', () {
      expect(groupMemberAddErrorText('group member limit reached'), '群成员已达上限');
    });

    test('服务端其他失败文案 → 原样透传', () {
      expect(groupMemberAddErrorText('网络异常，请稍后重试'), '网络异常，请稍后重试');
    });

    test('服务端无文案 → 兜底「添加群成员失败」', () {
      expect(groupMemberAddErrorText(null), '添加群成员失败');
      expect(groupMemberAddErrorText(''), '添加群成员失败');
    });
  });

  testWidgets('添加群成员失败（服务端上限文案）→ toast 显示映射文案', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final logic = Get.put<GroupInfoLogic>(_AddMemberFakeLogic(
      addGroupMembersApi: ({required groupId, required memberIds}) async =>
          (count: 0, message: '群成员数量已达上限'),
    ));

    await tester.pumpWidget(const GetMaterialApp(home: GroupInfoView()));
    await tester.pumpAndSettle();

    logic.addMembers(['u9']);
    await tester.pumpAndSettle();

    expect(find.text('群成员已达上限'), findsOneWidget,
        reason: '服务端上限失败必须给明确文案，不是笼统的「添加群成员失败」');
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 4)); // snackbar 定时器到期
    await tester.pumpAndSettle();
  });

  testWidgets('添加群成员成功 → toast 已添加 N 人', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final logic = Get.put<GroupInfoLogic>(_AddMemberFakeLogic(
      addGroupMembersApi: ({required groupId, required memberIds}) async =>
          (count: 2, message: ''),
    ));

    await tester.pumpWidget(const GetMaterialApp(home: GroupInfoView()));
    await tester.pumpAndSettle();

    logic.addMembers(['u9', 'u10']);
    await tester.pumpAndSettle();

    expect(find.text('已添加 2 人'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 4)); // snackbar 定时器到期
    await tester.pumpAndSettle();
  });
}
