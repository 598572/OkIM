import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/mine/change_password/change_password_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 修改密码页（ch7 账号与安全）：旧密码 + 新密码 + 确认
class ChangePasswordView extends GetView<ChangePasswordController> {
  const ChangePasswordView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        backgroundColor: OkColors.bgNav,
        elevation: 0,
        iconTheme: const IconThemeData(color: OkColors.textPrimary),
        title: Text(
          '修改密码'.tr,
          style: TextStyle(color: OkColors.textPrimary, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Form(
            key: controller.formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildPasswordField(
                  label: '旧密码'.tr,
                  controller: controller.oldPasswordController,
                  obscure: controller.obscureOldPassword,
                  toggle: controller.toggleOldPasswordVisibility,
                  validator: controller.validateOldPassword,
                ),
                const SizedBox(height: 16),
                _buildPasswordField(
                  label: '新密码（至少8位，含字母和数字）'.tr,
                  controller: controller.passwordController,
                  obscure: controller.obscurePassword,
                  toggle: controller.togglePasswordVisibility,
                  validator: controller.validatePassword,
                ),
                const SizedBox(height: 16),
                _buildPasswordField(
                  label: '确认新密码'.tr,
                  controller: controller.confirmPasswordController,
                  obscure: controller.obscureConfirmPassword,
                  toggle: controller.toggleConfirmPasswordVisibility,
                  validator: controller.validateConfirmPassword,
                ),
                const SizedBox(height: 32),
                _buildSubmitButton(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPasswordField({
    required String label,
    required TextEditingController controller,
    required RxBool obscure,
    required VoidCallback toggle,
    required String? Function(String?) validator,
  }) {
    return Obx(
      () => TextFormField(
        controller: controller,
        obscureText: obscure.value,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: OkColors.textSecondary),
          filled: true,
          fillColor: OkColors.surface,
          prefixIcon: const Icon(Icons.lock_outline, color: OkColors.textSecondary),
          suffixIcon: IconButton(
            icon: Icon(
              obscure.value ? Icons.visibility_off : Icons.visibility,
              color: OkColors.textTertiary,
            ),
            onPressed: toggle,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(OkRadius.r12)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(OkRadius.r12),
            borderSide: const BorderSide(color: OkColors.divider),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(OkRadius.r12),
            borderSide: const BorderSide(color: OkColors.primary),
          ),
        ),
        validator: validator,
      ),
    );
  }

  Widget _buildSubmitButton() {
    return Obx(
      () => SizedBox(
        height: 50,
        child: ElevatedButton(
          onPressed: controller.isLoading.value
              ? null
              : () async {
                  final ok = await controller.changePassword();
                  if (ok) {
                    Get.offAllNamed(RouterName.login);
                  }
                },
          style: ElevatedButton.styleFrom(
            backgroundColor: OkColors.primary,
            foregroundColor: OkColors.textInverse,
            disabledBackgroundColor: OkColors.primaryDisabled,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OkRadius.r12)),
          ),
          child: controller.isLoading.value
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2, color: OkColors.textInverse),
                )
              : Text('保存'.tr, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}
