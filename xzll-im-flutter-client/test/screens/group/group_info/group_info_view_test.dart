import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_logic.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_view.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../../helpers/fake_imsdk_manager.dart';

/// s-groupinfo 群聊信息页：5 列成员网格 + 末位邀请格子 + cell 组 + 危险组照稿渲染。
class _FakeLogic extends GroupInfoLogic {
  /// CH7W-032：清空记录的结果由测试控制（默认成功）
  bool clearRecordsResult = true;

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
    groupInfo.value = {
      'groupId': 'g1',
      'groupName': '测试群',
      'notice': '今晚 8 点开黑',
      'ownerId': 'someone_else',
    };
    isOwner.value = false;
    isAdmin.value = false;
    memberList.assignAll([
      {'userId': 'me', 'userFullName': '我'},
      {'userId': 'u2', 'userFullName': '阿伟'},
      {'userId': 'u3', 'userFullName': '张珊珊'},
      {'userId': 'u4', 'userFullName': '陈默'},
    ]);
  }

  @override
  Future<bool> clearChatRecords() async => clearRecordsResult;
}

void main() {
  testWidgets('群信息页照稿渲染：成员网格/邀请/cell/危险组，无红屏', (tester) async {
    // 放大视口让 ListView 整页（含底部危险组）一次性渲染
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'me', userName: '我');
    Get.put<IMSDKManager>(FakeIMSDKManager());
    Get.put<GroupInfoLogic>(_FakeLogic());

    await tester.pumpWidget(const GetMaterialApp(home: GroupInfoView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // gi-head
    expect(find.text('测试群'), findsWidgets);
    // NP-09：19 位雪花 ID 无人类可读性，群号行已隐藏（短号方案立项后再补）
    expect(find.textContaining('群号'), findsNothing);
    // 成员网格 + 邀请
    expect(find.text('阿伟'), findsOneWidget);
    expect(find.text('邀请'), findsOneWidget);
    // cell 组
    expect(find.text('群公告'), findsOneWidget);
    expect(find.text('今晚 8 点开黑'), findsOneWidget);
    expect(find.text('群聊名称'), findsOneWidget);
    expect(find.text('置顶聊天'), findsOneWidget);
    expect(find.text('消息免打扰'), findsOneWidget);
    // 非群主：危险组为退出群聊（红字行），无解散
    expect(find.text('退出群聊'), findsOneWidget);
    expect(find.text('解散群聊'), findsNothing);
    expect(find.text('清空聊天记录'), findsOneWidget);

    Get.reset();
  });

  testWidgets('开关交互：点置顶/免打扰行 → 状态翻转并落 controller', (tester) async {
    // Slice C 点名缺口：开关渲染已测，交互（点击翻转 + 落 controller）未测
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'me', userName: '我');
    Get.put<IMSDKManager>(FakeIMSDKManager());
    final logic = Get.put<GroupInfoLogic>(_FakeLogic());

    await tester.pumpWidget(const GetMaterialApp(home: GroupInfoView()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(logic.isPinned.value, isFalse);
    expect(logic.isMuted.value, isFalse);

    // 点置顶聊天行 → isPinned 翻转 true
    await tester.tap(find.text('置顶聊天'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(logic.isPinned.value, isTrue);

    // 点消息免打扰行 → isMuted 翻转 true
    await tester.tap(find.text('消息免打扰'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(logic.isMuted.value, isTrue);

    Get.reset();
  });

  testWidgets('清空聊天记录：确认后按真实结果 toast（成功路径，CH7W-032）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Get.testMode = true;
    Get.reset();
    Get.put(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
    Get.put<GroupInfoLogic>(_FakeLogic());

    await tester.pumpWidget(const GetMaterialApp(home: GroupInfoView()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('清空聊天记录'));
    await tester.pumpAndSettle();
    expect(find.text('清空后不可恢复，确定清空吗？'), findsOneWidget);

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();

    // 真实结果驱动：清空完成后才出现成功 toast（原实现不 await 先弹假成功）
    expect(find.text('已清空聊天记录'), findsOneWidget);
    expect(find.text('请先进入该群聊天页后清空'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 3)); // toast 定时器到期
    await tester.pumpAndSettle();
    Get.reset();
  });

  testWidgets('清空聊天记录：服务端失败 → 提示本机已清空/云端失败可重试（CH7W-032）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Get.testMode = true;
    Get.reset();
    Get.put(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
    final logic = _FakeLogic();
    logic.clearRecordsResult = false;
    Get.put<GroupInfoLogic>(logic);

    await tester.pumpWidget(const GetMaterialApp(home: GroupInfoView()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('清空聊天记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();

    expect(find.text('本机已清空；云端记录清理失败，稍后可重试'), findsOneWidget);
    expect(find.text('已清空聊天记录'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 3)); // toast 定时器到期
    await tester.pumpAndSettle();
    Get.reset();
  });
}
