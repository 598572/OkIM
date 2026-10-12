import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/enum/divice_type.dart';
import 'package:xzll_im_flutter_client/models/request/register_request.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_flutter_client/repository/impl/auth_repository_impl.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/verify_code_service.dart';

/// 注册上报的终端类型（抽成纯函数以便钉测）。
///
/// PP-058：必须来自真机，不得写死 android——与登录同源，服务端按
/// `userId:deviceTypeCode:md5` 分端存 token。
int buildRegisterTerminalTypeCode() => DeviceType.currentDeviceType.code;

class RegisterController extends GetxController {
  static RegisterController get to => Get.find();

  final formKey = GlobalKey<FormState>();
  final usernameController = TextEditingController();
  final passwordController = TextEditingController();
  final confirmPasswordController = TextEditingController();
  final phoneController = TextEditingController();
  final verifyCodeController = TextEditingController();
  final AuthRepository _repo = AuthRepositoryImpl();
  final VerifyCodeService _verifyCodeService = VerifyCodeService();

  final RxBool isLoading = false.obs;
  final RxBool obscurePassword = true.obs;
  final RxBool obscureConfirmPassword = true.obs;
  final RxInt selectedSex = 1.obs; // 1-男, 2-女
  final RxInt countdown = 0.obs; // 验证码倒计时(秒), 0表示可发送

  Timer? _countdownTimer;

  @override
  void onClose() {
    usernameController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    phoneController.dispose();
    verifyCodeController.dispose();
    _countdownTimer?.cancel();
    super.onClose();
  }

  /// 切换密码可见性
  void togglePasswordVisibility() {
    obscurePassword.toggle();
  }

  /// 切换确认密码可见性
  void toggleConfirmPasswordVisibility() {
    obscureConfirmPassword.toggle();
  }

  /// 设置性别
  void setSex(int sex) {
    selectedSex(sex);
  }

  /// 表单验证
  bool validateForm() {
    return formKey.currentState?.validate() ?? false;
  }

  /// 验证手机号
  String? validatePhone(String? value) {
    if (value == null || value.trim().isEmpty) {
      return '请输入手机号'.tr;
    }

    final phoneRegex = RegExp(r'^1[3-9]\d{9}$');
    if (!phoneRegex.hasMatch(value.trim())) {
      return '请输入有效的手机号'.tr;
    }

    return null;
  }

  /// 验证验证码
  String? validateVerifyCode(String? value) {
    if (value == null || value.trim().isEmpty) {
      return '请输入验证码'.tr;
    }
    if (value.trim().length < 4) {
      return '请输入有效的验证码'.tr;
    }
    return null;
  }

  /// 验证确认密码
  String? validateConfirmPassword(String? value) {
    if (value == null || value.isEmpty) {
      return '请再次输入密码'.tr;
    }
    if (value != passwordController.text) {
      return '两次输入的密码不一致'.tr;
    }
    return null;
  }

  /// 发送验证码
  Future<void> sendVerifyCode() async {
    final phone = phoneController.text.trim();
    if (phone.isEmpty || !RegExp(r'^1[3-9]\d{9}$').hasMatch(phone)) {
      _showErrorMessage('请先输入正确的手机号'.tr);
      return;
    }
    if (countdown.value > 0) return;

    try {
      final result = await _verifyCodeService.sendCode(phone);
      if (result.success) {
        _showSuccessMessage('验证码已发送'.tr);
        countdown(60);
        _startCountdown();
      } else {
        _showErrorMessage(result.message ?? '发送验证码失败'.tr);
      }
    } catch (e, s) {
      _showErrorMessage('发送验证码失败'.tr);
    }
  }

  /// 启动倒计时
  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final val = countdown.value - 1;
      if (val <= 0) {
        timer.cancel();
        countdown(0);
      } else {
        countdown(val);
      }
    });
  }

  /// 处理注册
  Future<void> handleRegister() async {
    if (!validateForm()) return;

    try {
      isLoading(true);

      final registerRequest = RegisterRequest(
        userName: usernameController.text.trim(),
        password: passwordController.text,
        phone: phoneController.text.trim(),
        verifyCode: verifyCodeController.text.trim(),
        sex: selectedSex.value,
        // PP-058：终端类型来自真机（原先写死 DeviceType.android.code）
        registerTerminalType: buildRegisterTerminalTypeCode(),
      );

      final result = await _register(registerRequest);

      if (result.success) {
        _showSuccessMessage('注册成功！请登录'.tr);
        Get.offNamed(RouterName.login);
      } else {
        _showErrorMessage(result.message ?? '注册失败'.tr);
      }
    } catch (e, s) {
      _showErrorMessage('网络异常，请稍后重试'.tr);
    } finally {
      isLoading(false);
    }
  }

  /// 用户注册逻辑
  Future<ApiResponse<User>> _register(RegisterRequest request) async {
    try {
      final resp = await _repo.register(request);
      if ((resp['code'] == 1) || resp['success'] == true) {
        // 服务器可能返回 data 中的用户信息，也可能没有
        User user;
        if (resp['data'] != null) {
          user = User.fromJson(resp['data']);
        } else {
          user = User(
            id: '',
            userName: request.userName,
            phone: request.phone,
            sex: request.sex,
          );
        }
        return ApiResponse.success(user);
      }
      return ApiResponse.error(resp['msg'] ?? resp['message'] ?? '注册失败'.tr);
    } catch (e, s) {
      info('注册异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 返回登录页面
  void navigateBack() {
    Get.back();
  }

  /// 显示成功消息
  void _showSuccessMessage(String message) {
    Get.snackbar(
      '成功'.tr,
      message,
      backgroundColor: Colors.green,
      colorText: Colors.white,
      snackPosition: SnackPosition.TOP,
      duration: const Duration(seconds: 2),
    );
  }

  /// 显示错误消息
  void _showErrorMessage(String message) {
    Get.snackbar(
      '错误'.tr,
      message,
      backgroundColor: Colors.red,
      colorText: Colors.white,
      snackPosition: SnackPosition.TOP,
      duration: const Duration(seconds: 3),
    );
  }
}
