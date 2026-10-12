import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/services/account_service.dart';
import 'package:xzll_im_flutter_client/utils/password_validator.dart' as pv;

/// 修改密码控制器（ch7 账号与安全）
class ChangePasswordController extends GetxController {
  ChangePasswordController({AccountService? accountService})
    : _accountService = accountService ?? AccountService();

  final formKey = GlobalKey<FormState>();
  final oldPasswordController = TextEditingController();
  final passwordController = TextEditingController();
  final confirmPasswordController = TextEditingController();

  final AccountService _accountService;

  final RxBool isLoading = false.obs;
  final RxBool obscureOldPassword = true.obs;
  final RxBool obscurePassword = true.obs;
  final RxBool obscureConfirmPassword = true.obs;

  @override
  void onClose() {
    oldPasswordController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    super.onClose();
  }

  void toggleOldPasswordVisibility() => obscureOldPassword.toggle();

  void togglePasswordVisibility() => obscurePassword.toggle();

  void toggleConfirmPasswordVisibility() => obscureConfirmPassword.toggle();

  bool validateForm() => formKey.currentState?.validate() ?? false;

  String? validateOldPassword(String? value) {
    if (value == null || value.isEmpty) return '请输入旧密码'.tr;
    return null;
  }

  String? validatePassword(String? value) => pv.validatePassword(value);

  String? validateConfirmPassword(String? value) =>
      pv.validatePasswordConfirm(passwordController.text, value);

  /// 提交修改
  Future<bool> changePassword() async {
    if (!validateForm() || isLoading.value) return false;
    final userId = Get.find<AppData>().user.value.id;
    if (userId.isEmpty) {
      _snackbar('错误'.tr, '用户未登录'.tr, snackPosition: SnackPosition.TOP);
      return false;
    }
    isLoading(true);
    try {
      final result = await _accountService.changePassword(
        userId: userId,
        oldPassword: oldPasswordController.text,
        newPassword: passwordController.text.trim(),
      );
      if (result.success) {
        _snackbar('成功'.tr, '密码修改成功'.tr, snackPosition: SnackPosition.TOP);
        return true;
      }
      _snackbar('错误'.tr, result.message ?? '密码修改失败'.tr, snackPosition: SnackPosition.TOP);
      return false;
    } catch (e, s) {
      error('修改密码失败: $e', s);
      _snackbar('错误'.tr, '密码修改失败'.tr, snackPosition: SnackPosition.TOP);
      return false;
    } finally {
      isLoading(false);
    }
  }

  /// Get.snackbar 在无 context（纯 dart 测试）下会抛错，统一防御
  void _snackbar(String title, String message, {SnackPosition snackPosition = SnackPosition.TOP}) {
    if (Get.context != null) {
      Get.snackbar(title, message, snackPosition: snackPosition);
    }
  }
}
