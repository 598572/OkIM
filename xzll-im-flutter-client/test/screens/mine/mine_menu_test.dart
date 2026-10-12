import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/screens/mine/mine_view.dart';
import 'package:xzll_im_flutter_client/services/data_base_service.dart';

/// mine 页菜单测试（ch7d 片4 照稿 s-me：四宫格 + 装扮中心 + 设置）。
///
/// 支付/卡包仍为移除项；表情不再是摆设（ch7d 起接入表情商店 s-stickers）。
class _FakeDataBaseService extends DataBaseService {
  @override
  Future<void> initDatabase({required String userId}) async {}

  @override
  Future<UserInfo?> getUserInfo(String userId) async => null;

  @override
  Future<bool> saveUserInfo(UserInfo userInfo) async => true;
}

class _FakeProfileController extends ProfileController {
  @override
  void onInit() {
    // 测试环境跳过数据库/网络加载，直接注入用户信息
  }
}

void main() {
  testWidgets('mine 页不再出现支付/卡包/表情摆设项，保留收藏/朋友圈/设置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'u1', userName: '测试用户');
    Get.put<DataBaseService>(_FakeDataBaseService());

    final controller = _FakeProfileController();
    Get.put<ProfileController>(controller);
    controller.userInfo.value = const UserInfo(
      userId: 'u1',
      userName: '测试用户',
      userFullName: '测试用户',
    );

    await tester.pumpWidget(const GetMaterialApp(home: MineView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull); // 无红屏

    // 摆设项已删除
    expect(find.text('支付'), findsNothing);
    expect(find.text('卡包'), findsNothing);

    // 保留项正常渲染（表情 ch7d 起为表情商店入口）
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('朋友圈'), findsOneWidget);
    expect(find.text('表情'), findsOneWidget);
    expect(find.text('我的动态'), findsOneWidget);
    expect(find.text('装扮中心'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    // 状态胶囊默认在线（本地闭环）
    expect(find.text('在线'), findsOneWidget);

    Get.reset();
  });

  testWidgets('mine 页加载完成前（userInfo 为 null）渲染不红屏', (tester) async {
    // 回归：mine_view 曾用 userInfo.value! 空断言，冷启动首次 build 必红屏
    //（测试注入 testUserInfo 会漏网，此用例不注入，钉加载态）
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'u1', userName: '测试用户');
    Get.put<DataBaseService>(_FakeDataBaseService());
    Get.put<ProfileController>(_FakeProfileController()); // userInfo 保持 null

    await tester.pumpWidget(const GetMaterialApp(home: MineView()));
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull); // 无红屏

    Get.reset();
  });
}
