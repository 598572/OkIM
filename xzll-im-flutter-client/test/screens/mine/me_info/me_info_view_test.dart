import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/screens/mine/me_info/me_info_view.dart';
import 'package:xzll_im_flutter_client/services/data_base_service.dart';

/// s-meinfo 个人信息页：两组 cell 照稿渲染 + 状态胶囊/签名本地字段，无红屏。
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
  void onInit() {}
}

void main() {
  testWidgets('meinfo 两组 cell 渲染 + 昵称同步展示', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'u1', userName: 'okim_1024');
    Get.put<DataBaseService>(_FakeDataBaseService());
    final controller = _FakeProfileController();
    Get.put<ProfileController>(controller);
    controller.userInfo.value = const UserInfo(
      userId: 'u1',
      userName: 'okim_1024',
      userFullName: '林小风',
      sex: 1,
    );

    await tester.pumpWidget(const GetMaterialApp(home: MeInfoView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // 第一组：头像/昵称/OkIM号/性别
    expect(find.text('头像'), findsOneWidget);
    expect(find.text('昵称'), findsOneWidget);
    expect(find.text('OkIM 号'), findsOneWidget);
    expect(find.text('okim_1024'), findsWidgets);
    expect(find.text('男'), findsOneWidget);
    // 第二组：签名 + 二维码
    expect(find.text('个性签名'), findsOneWidget);
    expect(find.text('保持热爱，奔赴山海'), findsOneWidget);
    expect(find.text('我的二维码'), findsOneWidget);

    Get.reset();
  });

  testWidgets('CH7W-010 性别映射：0女/1男/2其他/-1未设置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'u1', userName: 'okim_1024');
    Get.put<DataBaseService>(_FakeDataBaseService());
    final controller = _FakeProfileController();
    Get.put<ProfileController>(controller);
    controller.userInfo.value =
        const UserInfo(userId: 'u1', userName: 'okim_1024');

    await tester.pumpWidget(const GetMaterialApp(home: MeInfoView()));
    await tester.pumpAndSettle();

    // 模型契约（user_info.dart）：0=女/1=男/2=其他，未知落「未设置」
    const cases = [(0, '女'), (1, '男'), (2, '其他'), (-1, '未设置')];
    for (final (sex, label) in cases) {
      // 与生产 updateSex 同款写法（CH7W-049 后走 _setUserInfo 等效路径）：
      // 渲染源是 userInfo.value（CH7W-060 第二实例起本页 Obx 只订阅它），
      // 先置 null 打破 UserInfo.==(仅比 userId) 的 Rx 短路强制通知；
      // testUserInfo 作为非响应式镜像同步，供命令式流程读取。
      final updated = controller.userInfo.value!.copyWith(sex: sex);
      controller.userInfo
        ..value = null
        ..value = updated;
      controller.testUserInfo = updated;
      await tester.pump();
      expect(find.text(label), findsOneWidget,
          reason: 'sex=$sex 的性别 cell 应显示「$label」，不得落入「未设置」');
    }
    expect(tester.takeException(), isNull);

    Get.reset();
  });
}
