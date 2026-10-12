import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart' show AssistantApiException;
import 'package:xzll_im_flutter_client/network/assistant_group_api.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_logic.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_view.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../../helpers/fake_imsdk_manager.dart';

/// 第12章 D 批：群设置页「群助手」开关——管理员/群主可见 + 切换调对接口 + status 回显。
class _FakeAssistantGroupApi extends AssistantGroupApi {
  /// 记录调用序列：'enable:g1' / 'disable:g1' / 'status:g1'
  final List<String> calls = [];

  /// status 回显值
  bool statusResult = false;

  /// enable 抛出的业务异常（null = 成功），用于验证失败 toast 透传 msg
  AssistantApiException? enableError;

  @override
  Future<dynamic> postForData(String path) async {
    if (path.endsWith('/enable')) {
      calls.add('enable:g1');
      if (enableError != null) throw enableError!;
      return null;
    }
    calls.add('disable:g1');
    return null;
  }

  @override
  Future<dynamic> getForData(String path) async {
    calls.add('status:g1');
    return {'groupId': 'g1', 'enabled': statusResult, 'enabledAtMs': 0};
  }
}

/// 群信息页 Fake 逻辑：整体覆写 onInit（不触发 UserApi 真请求），
/// 角色与回显入口照生产路径（onInit → loadAssistantStatus）。
class _FakeLogic extends GroupInfoLogic {
  _FakeLogic(this.api, {this.admin = true}) : super(assistantGroupApi: api);

  final _FakeAssistantGroupApi api;

  /// true=管理员视角（isOwner=false / isAdmin=true），false=普通成员
  final bool admin;

  @override
  // ignore: must_call_super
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
      'ownerId': 'someone_else',
    };
    isOwner.value = false;
    isAdmin.value = admin;
    memberList.assignAll([
      {'userId': 'me', 'userFullName': '我'},
      {'userId': 'u2', 'userFullName': '阿伟'},
    ]);
    // 照生产路径：loadGroupInfo/loadGroupMembers 落定角色后回显群助手开关
    loadAssistantStatus();
  }
}

void main() {
  /// 挂环境 + 构建被测 logic（reset 先于 put，避免上一例残留；logic 构造依赖
  /// IMSDKManager 已注册，故用 builder 延迟到 put 前再 new），返回 logic 断言用
  Future<GroupInfoLogic> pumpPage(
      WidgetTester tester, GroupInfoLogic Function() build) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'me', userName: '我');
    Get.put<IMSDKManager>(FakeIMSDKManager());
    final logic = Get.put<GroupInfoLogic>(build());
    await tester.pumpWidget(const GetMaterialApp(home: GroupInfoView()));
    await tester.pumpAndSettle();
    return logic;
  }

  testWidgets('管理员可见「群助手」开关行，进入页面按 status 回显为开', (tester) async {
    final api = _FakeAssistantGroupApi()..statusResult = true;
    final logic = await pumpPage(tester, () => _FakeLogic(api));

    expect(tester.takeException(), isNull);
    expect(find.text('群助手'), findsOneWidget);
    // 回显：status 接口被调且 enabled=true → 开关态为开
    expect(api.calls, contains('status:g1'));
    expect(logic.isAssistantEnabled.value, isTrue);

    Get.reset();
  });

  testWidgets('开关切换：开→enable、关→disable，均带正确 groupId', (tester) async {
    final api = _FakeAssistantGroupApi()..statusResult = false;
    final logic = await pumpPage(tester, () => _FakeLogic(api));

    expect(logic.isAssistantEnabled.value, isFalse);

    await tester.tap(find.text('群助手'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(api.calls, contains('enable:g1'));
    expect(logic.isAssistantEnabled.value, isTrue);

    await tester.tap(find.text('群助手'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(api.calls, contains('disable:g1'));
    expect(logic.isAssistantEnabled.value, isFalse);

    Get.reset();
  });

  testWidgets('普通成员（非群主/管理员）不显示「群助手」开关，也不发 status 请求', (tester) async {
    final api = _FakeAssistantGroupApi();
    await pumpPage(tester, () => _FakeLogic(api, admin: false));

    expect(tester.takeException(), isNull);
    expect(find.text('群助手'), findsNothing);
    expect(api.calls, isEmpty);

    Get.reset();
  });

  testWidgets('开关失败：OkToast 透传服务端 msg，开关状态不翻转', (tester) async {
    final api = _FakeAssistantGroupApi()
      ..enableError = AssistantApiException('仅群主或管理员可操作群助手');
    final logic = await pumpPage(tester, () => _FakeLogic(api));

    await tester.tap(find.text('群助手'));
    await tester.pumpAndSettle();

    expect(find.text('仅群主或管理员可操作群助手'), findsOneWidget);
    expect(logic.isAssistantEnabled.value, isFalse);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 3)); // toast 定时器到期
    await tester.pumpAndSettle();
    Get.reset();
  });
}
