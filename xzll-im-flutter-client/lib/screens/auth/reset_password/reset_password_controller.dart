import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/services/account_service.dart';
import 'package:xzll_im_flutter_client/services/verify_code_service.dart';
import 'package:xzll_im_flutter_client/utils/password_validator.dart' as pv;

/// 忘记密码控制器（ch7 账号管理）
///
/// 流程：手机号 → 发验证码 → 输入验证码 + 新密码 → 服务端重置 → 返回登录页
class ResetPasswordController extends GetxController {
  ResetPasswordController({
    VerifyCodeService? verifyCodeService,
    AccountService? accountService,
  }) : _verifyCodeService = verifyCodeService ?? VerifyCodeService(),
       _accountService = accountService ?? AccountService();

  final formKey = GlobalKey<FormState>();
  final phoneController = TextEditingController();
  final verifyCodeController = TextEditingController();
  final passwordController = TextEditingController();
  final confirmPasswordController = TextEditingController();

  final VerifyCodeService _verifyCodeService;
  final AccountService _accountService;

  final RxBool isLoading = false.obs;
  final RxBool obscurePassword = true.obs;
  final RxBool obscureConfirmPassword = true.obs;
  final RxInt countdown = 0.obs;

  Timer? _countdownTimer;

  @override
  void onClose() {
    phoneController.dispose();
    verifyCodeController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    _countdownTimer?.cancel();
    super.onClose();
  }

  void togglePasswordVisibility() => obscurePassword.toggle();

  void toggleConfirmPasswordVisibility() => obscureConfirmPassword.toggle();

  bool validateForm() => formKey.currentState?.validate() ?? false;

  String? validatePhone(String? value) => pv.validatePhone(value);

  String? validateVerifyCode(String? value) {
    if (value == null || value.trim().isEmpty) return '请输入验证码'.tr;
    if (value.trim().length < 4) return '请输入有效的验证码'.tr;
    return null;
  }

  String? validatePassword(String? value) => pv.validatePassword(value);

  String? validateConfirmPassword(String? value) =>
      pv.validatePasswordConfirm(passwordController.text, value);

  /// 发送验证码
  Future<void> sendVerifyCode() async {
    final phoneError = pv.validatePhone(phoneController.text);
    if (phoneError != null) {
      _showErrorMessage(phoneError);
      return;
    }
    if (countdown.value > 0) return;

    final result = await _verifyCodeService.sendCode(phoneController.text.trim());
    if (result.success) {
      _showSuccessMessage('验证码已发送'.tr);
      countdown(60);
      _startCountdown();
    } else {
      _showErrorMessage(result.message ?? '发送验证码失败'.tr);
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (countdown.value <= 1) {
        t.cancel();
        countdown(0);
      } else {
        countdown(countdown.value - 1);
      }
    });
  }

  /// 提交重置
  Future<void> resetPassword() async {
    if (!validateForm() || isLoading.value) return;
    isLoading(true);
    try {
      final result = await _accountService.resetPasswordByPhone(
        phone: phoneController.text.trim(),
        verifyCode: verifyCodeController.text.trim(),
        newPassword: passwordController.text.trim(),
      );
      if (result.success) {
        _showSuccessMessage('密码重置成功，请登录'.tr);
        Get.back(result: true);
      } else {
        _showErrorMessage(result.message ?? '密码重置失败'.tr);
      }
    } catch (e, s) {
      error('重置密码失败: $e', s);
      _showErrorMessage('密码重置失败'.tr);
    } finally {
      isLoading(false);
    }
  }

  void _showSuccessMessage(String message) {
    _snackbar('成功'.tr, message, snackPosition: SnackPosition.TOP);
  }

  void _showErrorMessage(String message) {
    _snackbar('错误'.tr, message, snackPosition: SnackPosition.TOP);
  }

  /// Get.snackbar 在无 context（纯 dart 测试）下会抛错，统一防御
  void _snackbar(String title, String message, {SnackPosition snackPosition = SnackPosition.TOP}) {
    if (Get.context != null) {
      Get.snackbar(title, message, snackPosition: snackPosition);
    }
  }
}
