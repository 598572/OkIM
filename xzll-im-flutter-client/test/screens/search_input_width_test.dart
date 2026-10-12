import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_view.dart';
import 'package:xzll_im_flutter_client/screens/user_search_screen.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/fake_imsdk_manager.dart';

/// ch7 问题4：通讯录搜索框 + 添加朋友输入框必须真全宽
/// （用户实测「非常窄」→ 用渲染宽度断言钉死：≥ 屏宽 - 32（左右 16 边距），
/// 高 48 胶囊；添加朋友页输入区 = 全宽 - 32 - 搜索按钮 - 8 间距）。
class _TestContactsLogic extends ContactsLogic {
  @override
  // ignore: must_call_super
  void onInit() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    Get.delete<ContactsLogic>(force: true);
    Get.delete<IMSDKManager>(force: true);
    Get.delete<AppData>(force: true);
    Get.reset();
  });

  testWidgets('通讯录搜索框渲染宽度 ≥ 屏宽-32，高 48', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Get.put<AppData>(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
    final logic = Get.put<ContactsLogic>(_TestContactsLogic());
    // 灌一个好友让页面进入 normal 态（空列表走 empty 态没有搜索框）
    logic.friendList.assignAll(
        [Friend(friendId: 'u1', friendName: 'A')]);

    await tester.pumpWidget(const GetMaterialApp(home: ContactsView()));
    await tester.pump();

    final box = tester.getSize(find.byType(TextField).first);
    expect(box.width, greaterThanOrEqualTo(400 - 32),
        reason: '通讯录搜索框必须占满屏宽减 16*2 边距');
    expect(box.height, 48);
    expect(tester.takeException(), isNull);
  });

  testWidgets('添加朋友输入框渲染宽度 ≥ 屏宽-32（无按钮全宽），高 48', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Get.put<AppData>(AppData());

    await tester.pumpWidget(const GetMaterialApp(home: UserSearchScreen()));
    await tester.pump();

    final box = tester.getSize(find.byType(TextField).first);
    // 全宽 400 - 左右边距 32 - 间距 8 - 搜索按钮（约 62.5）≈ 297；留 7px 余量
    expect(box.width, greaterThanOrEqualTo(400-32),
        reason: '添加朋友输入框不得被额外限宽');
    expect(box.height, 48);
    expect(tester.takeException(), isNull);
  });
}
