import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/screens/group/group_create/group_create_logic.dart';
import 'package:xzll_im_flutter_client/screens/group/group_create/group_create_view.dart';

/// s-newgroup 创建群聊：好友行圆勾选 + 底栏「发起群聊（N 人）」<2 人禁用态。
class _FakeLogic extends GroupCreateLogic {
  @override
  void onInit() {
    // 测试环境跳过网络加载
  }
}

UserInfo _f(String id, String name) =>
    UserInfo(userId: id, userName: name, userFullName: name);

void main() {
  testWidgets('好友选择计数 + <2 人按钮禁用（opacity .4），无红屏', (tester) async {
    Get.testMode = true;
    Get.reset();
    final logic = _FakeLogic();
    Get.put<GroupCreateLogic>(logic);
    logic.friendList.assignAll([_f('a', '阿伟'), _f('b', '张珊珊'), _f('c', '陈默')]);

    await tester.pumpWidget(const GetMaterialApp(home: GroupCreateView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('选择至少 2 位好友'), findsOneWidget);
    expect(find.text('发起群聊（0 人）'), findsOneWidget);

    // 未选满 2 人：按钮为禁用态（Opacity 0.4，Opacity 是文本的祖先）
    final disabled = tester.widget<Opacity>(find.ancestor(
      of: find.text('发起群聊（0 人）'),
      matching: find.byType(Opacity),
    ));
    expect(disabled.opacity, 0.4);

    // 选 2 人后按钮点亮、计数同步
    await tester.tap(find.text('阿伟'));
    await tester.pump();
    await tester.tap(find.text('张珊珊'));
    await tester.pump();
    expect(find.text('发起群聊（2 人）'), findsOneWidget);
    final enabled = tester.widget<Opacity>(find.ancestor(
      of: find.text('发起群聊（2 人）'),
      matching: find.byType(Opacity),
    ));
    expect(enabled.opacity, 1.0);

    // 再点一次取消选择，计数回落
    await tester.tap(find.text('阿伟'));
    await tester.pump();
    expect(find.text('发起群聊（1 人）'), findsOneWidget);
    expect(tester.takeException(), isNull);

    Get.reset();
  });
}
