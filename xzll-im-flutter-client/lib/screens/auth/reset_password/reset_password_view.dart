import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/auth/reset_password/reset_password_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 忘记密码页（ch7 账号管理）：手机号 + 验证码 + 新密码重置
class ResetPasswordView extends GetView<ResetPasswordController> {
  const ResetPasswordView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.surface,
      appBar: AppBar(
        backgroundColor: OkColors.surface,
        elevation: 0,
        iconTheme: const IconThemeData(color: OkColors.textPrimary),
        title: Text(
          '忘记密码'.tr,
          style: TextStyle(color: OkColors.textPrimary, fontWeight: FontWeight.w600),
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
                const SizedBox(height: 12),
                Text(
                  '重置密码'.tr,
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: OkColors.textPrimary),
                ),
                const SizedBox(height: 8),
                Text(
                  '输入注册手机号，通过短信验证码重置密码'.tr,
                  style: TextStyle(fontSize: 14, color: OkColors.textSecondary),
                ),
                const SizedBox(height: 28),
                _buildPhoneField(),
                const SizedBox(height: 16),
                _buildVerifyCodeField(),
                const SizedBox(height: 16),
                _buildPasswordField(),
                const SizedBox(height: 16),
                _buildConfirmPasswordField(),
                const SizedBox(height: 32),
                _buildSubmitButton(),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPhoneField() {
    return TextFormField(
      controller: controller.phoneController,
      keyboardType: TextInputType.phone,
      decoration: _inputDecoration('手机号'.tr, Icons.phone_outlined),
      validator: controller.validatePhone,
      textInputAction: TextInputAction.next,
    );
  }

  Widget _buildVerifyCodeField() {
    return Obx(
      () => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextFormField(
              controller: controller.verifyCodeController,
              keyboardType: TextInputType.number,
              decoration: _inputDecoration('验证码'.tr, Icons.sms_outlined),
              validator: controller.validateVerifyCode,
              textInputAction: TextInputAction.next,
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            height: 56,
            child: OutlinedButton(
              onPressed: controller.countdown.value > 0 ? null : controller.sendVerifyCode,
              style: OutlinedButton.styleFrom(
                foregroundColor: OkColors.primary,
                side: const BorderSide(color: OkColors.primary),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(
                controller.countdown.value > 0 ? '${controller.countdown.value}s' : '获取验证码'.tr,
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordField() {
    return Obx(
      () => TextFormField(
        controller: controller.passwordController,
        obscureText: controller.obscurePassword.value,
        decoration: _inputDecoration('新密码'.tr, Icons.lock_outline).copyWith(
          suffixIcon: IconButton(
            icon: Icon(
              controller.obscurePassword.value ? Icons.visibility_off : Icons.visibility,
              color: OkColors.textTertiary,
            ),
            onPressed: controller.togglePasswordVisibility,
          ),
        ),
        validator: controller.validatePassword,
        textInputAction: TextInputAction.next,
      ),
    );
  }

  Widget _buildConfirmPasswordField() {
    return Obx(
      () => TextFormField(
        controller: controller.confirmPasswordController,
        obscureText: controller.obscureConfirmPassword.value,
        decoration: _inputDecoration('确认新密码'.tr, Icons.lock_outline).copyWith(
          suffixIcon: IconButton(
            icon: Icon(
              controller.obscureConfirmPassword.value ? Icons.visibility_off : Icons.visibility,
              color: OkColors.textTertiary,
            ),
            onPressed: controller.toggleConfirmPasswordVisibility,
          ),
        ),
        validator: controller.validateConfirmPassword,
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => controller.resetPassword(),
      ),
    );
  }

  Widget _buildSubmitButton() {
    return Obx(
      () => SizedBox(
        height: 50,
        child: ElevatedButton(
          onPressed: controller.isLoading.value ? null : controller.resetPassword,
          style: ElevatedButton.styleFrom(
            backgroundColor: OkColors.primary,
            foregroundColor: OkColors.textInverse,
            disabledBackgroundColor: OkColors.primaryDisabled,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: controller.isLoading.value
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2, color: OkColors.textInverse),
                )
              : Text('重置密码'.tr, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String label, IconData icon) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: OkColors.textSecondary),
      prefixIcon: Icon(icon, color: OkColors.textSecondary),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: OkColors.divider),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: OkColors.primary),
      ),
    );
  }
}
