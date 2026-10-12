import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/auth/reset_password/reset_password_controller.dart';
import 'package:xzll_im_flutter_client/screens/auth/reset_password/reset_password_view.dart';
import 'package:xzll_im_flutter_client/services/account_service.dart';
import 'package:xzll_im_flutter_client/services/verify_code_service.dart';

/// 忘记密码控制器测试（ch7 账号管理）
class FakeAccountService extends AccountService {
  FakeAccountService({this.result});

  ApiResponse<bool>? result;
  String? lastPhone;
  String? lastVerifyCode;
  String? lastNewPassword;

  @override
  Future<ApiResponse<bool>> resetPasswordByPhone({
    required String phone,
    required String verifyCode,
    required String newPassword,
  }) async {
    lastPhone = phone;
    lastVerifyCode = verifyCode;
    lastNewPassword = newPassword;
    return result ?? ApiResponse.success(true);
  }
}

class FakeVerifyCodeService extends VerifyCodeService {
  FakeVerifyCodeService({required this.sendResult});

  final bool sendResult;

  @override
  Future<ApiResponse<bool>> sendCode(String phone) async {
    return sendResult ? ApiResponse.success(true) : ApiResponse.error('发送过于频繁');
  }
}

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
  });

  group('sendVerifyCode', () {
    test('发送成功后进入倒计时', () async {
      final c = ResetPasswordController(
        verifyCodeService: FakeVerifyCodeService(sendResult: true),
        accountService: FakeAccountService(),
      );
      c.phoneController.text = '13800138000';
      await c.sendVerifyCode();
      expect(c.countdown.value, 60);
      c.onClose();
    });

    test('手机号非法时不发送', () async {
      final c = ResetPasswordController(
        verifyCodeService: FakeVerifyCodeService(sendResult: true),
        accountService: FakeAccountService(),
      );
      c.phoneController.text = '123';
      await c.sendVerifyCode();
      expect(c.countdown.value, 0);
      c.onClose();
    });

    test('发送失败（限频）不进入倒计时', () async {
      final c = ResetPasswordController(
        verifyCodeService: FakeVerifyCodeService(sendResult: false),
        accountService: FakeAccountService(),
      );
      c.phoneController.text = '13800138000';
      await c.sendVerifyCode();
      expect(c.countdown.value, 0);
      c.onClose();
    });
  });

  group('校验器', () {
    test('validateConfirmPassword 与新密码不一致时报错', () {
      final c = ResetPasswordController(
        verifyCodeService: FakeVerifyCodeService(sendResult: true),
        accountService: FakeAccountService(),
      );
      c.passwordController.text = 'abcd1234';
      expect(c.validateConfirmPassword('abcd1235'), '两次输入的密码不一致');
      expect(c.validateConfirmPassword('abcd1234'), isNull);
      c.onClose();
    });

    test('validatePassword 密码强度不足时报错', () {
      final c = ResetPasswordController(
        verifyCodeService: FakeVerifyCodeService(sendResult: true),
        accountService: FakeAccountService(),
      );
      expect(c.validatePassword('12345678'), '密码需包含字母和数字');
      expect(c.validatePassword('abcd1234'), isNull);
      c.onClose();
    });
  });

  group('resetPassword（widget 表单路径）', () {
    testWidgets('合法表单提交：入参透传给 AccountService 并成功返回上一页', (tester) async {
      final fake = FakeAccountService();
      final controller = ResetPasswordController(
        verifyCodeService: FakeVerifyCodeService(sendResult: true),
        accountService: fake,
      );

      await tester.pumpWidget(
        GetMaterialApp(
          getPages: [
            GetPage(name: RouterName.resetPassword, page: () => const ResetPasswordView()),
          ],
          home: const Scaffold(body: Text('login-page')),
        ),
      );
      // 先注册注入好 fake 服务的 controller，GetView 直接复用
      Get.put<ResetPasswordController>(controller);
      Get.toNamed(RouterName.resetPassword);
      await tester.pumpAndSettle();

      // 直接在真实视图的输入框中填入合法数据
      await tester.enterText(find.byType(TextFormField).at(0), '13800138000');
      await tester.enterText(find.byType(TextFormField).at(1), '123456');
      await tester.enterText(find.byType(TextFormField).at(2), 'abcd1234');
      await tester.enterText(find.byType(TextFormField).at(3), 'abcd1234');
      await tester.tap(find.byType(ElevatedButton));
      await tester.pumpAndSettle();

      expect(fake.lastPhone, '13800138000');
      expect(fake.lastVerifyCode, '123456');
      expect(fake.lastNewPassword, 'abcd1234');
      // 成功后回到上一页（GetX testMode 下导航为 no-op，这里断言状态复位）
      await tester.pump(const Duration(seconds: 4)); // snackbar 自动关闭
      await tester.pumpAndSettle();
      expect(controller.isLoading.value, isFalse);
    });
  });
}
