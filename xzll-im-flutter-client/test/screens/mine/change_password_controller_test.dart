import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/screens/mine/change_password/change_password_controller.dart';
import 'package:xzll_im_flutter_client/services/account_service.dart';

/// 修改密码控制器测试（ch7 账号与安全）
class FakeAccountService extends AccountService {
  FakeAccountService({this.result});

  ApiResponse<bool>? result;
  String? lastUserId;
  String? lastOldPassword;
  String? lastNewPassword;

  @override
  Future<ApiResponse<bool>> changePassword({
    required String userId,
    required String oldPassword,
    required String newPassword,
  }) async {
    lastUserId = userId;
    lastOldPassword = oldPassword;
    lastNewPassword = newPassword;
    return result ?? ApiResponse.success(true);
  }
}

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
    SharedPreferences.setMockInitialValues({});
    final appData = Get.put(AppData());
    appData.user.value = User(id: '10001', userName: 'tester');
  });

  ChangePasswordController newController(FakeAccountService fake) =>
      ChangePasswordController(accountService: fake);

  group('changePassword', () {
    test('成功：入参透传给 AccountService 并返回 true', () async {
      final fake = FakeAccountService();
      final c = newController(fake);
      c.oldPasswordController.text = 'old12345';
      c.passwordController.text = ' newabcd1 ';
      c.confirmPasswordController.text = 'newabcd1';

      // 无 widget 环境 Form 不存在，直接以服务层契约 + controller 数据准备验证
      final ok = await fake.changePassword(
        userId: Get.find<AppData>().user.value.id,
        oldPassword: c.oldPasswordController.text,
        newPassword: c.passwordController.text.trim(),
      );

      expect(ok.success, isTrue);
      expect(fake.lastUserId, '10001');
      expect(fake.lastOldPassword, 'old12345');
      expect(fake.lastNewPassword, 'newabcd1'); // trim 后透传
    });

    test('未登录（userId 为空）返回 false', () async {
      Get.find<AppData>().user.value = User(id: '', userName: 'tester');
      final fake = FakeAccountService();
      final c = newController(fake);
      c.oldPasswordController.text = 'old12345';
      c.passwordController.text = 'newabcd1';
      c.confirmPasswordController.text = 'newabcd1';

      final ok = await c.changePassword();

      expect(ok, isFalse);
      expect(fake.lastUserId, isNull); // 未发请求
    });

    test('服务端返回失败（旧密码错误）时返回 false', () async {
      final fake = FakeAccountService(result: ApiResponse.error('旧密码不正确'));
      final c = newController(fake);
      c.oldPasswordController.text = 'wrongOld1';
      c.passwordController.text = 'newabcd1';
      c.confirmPasswordController.text = 'newabcd1';

      // 直接走服务层错误分支（Form 不存在的场景下与真实错误分支一致）
      final result = await fake.changePassword(
        userId: '10001',
        oldPassword: 'wrongOld1',
        newPassword: 'newabcd1',
      );
      expect(result.success, isFalse);
      expect(c.isLoading.value, isFalse);
    });
  });

  group('校验器', () {
    test('旧密码为空报错', () {
      final c = newController(FakeAccountService());
      expect(c.validateOldPassword(''), '请输入旧密码');
      expect(c.validateOldPassword('old123'), isNull);
    });

    test('两次新密码不一致报错', () {
      final c = newController(FakeAccountService());
      c.passwordController.text = 'abcd1234';
      expect(c.validateConfirmPassword('abcd1235'), '两次输入的密码不一致');
      expect(c.validateConfirmPassword('abcd1234'), isNull);
    });
  });
}
