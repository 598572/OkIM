/// 密码/手机号表单校验纯函数（ch7 账号管理）
///
/// 抽成纯函数便于单测：改密页、忘记密码页共用同一套规则。
/// 规则与服务端 UserServiceImpl 保持一致：
/// - 密码：至少8位，包含字母和数字
/// - 手机号：11位，1开头，第二位3-9
library;

import 'package:get/get.dart';

const int kPasswordMinLength = 8;

final RegExp _passwordPattern = RegExp(r'^(?=.*[A-Za-z])(?=.*\d).{8,}$');
final RegExp _phonePattern = RegExp(r'^1[3-9]\d{9}$');

/// 校验密码（新密码/重置密码共用）
String? validatePassword(String? value) {
  final v = value?.trim() ?? '';
  if (v.isEmpty) return '请输入密码'.tr;
  if (v.length < kPasswordMinLength) {
    return '密码至少 @n 位'.trParams({'n': '$kPasswordMinLength'});
  }
  if (!_passwordPattern.hasMatch(v)) return '密码需包含字母和数字'.tr;
  return null;
}

/// 校验两次密码输入一致（confirm 为用户再次输入的值）
String? validatePasswordConfirm(String? newPassword, String? confirm) {
  final c = confirm ?? '';
  if (c.isEmpty) return '请再次输入密码'.tr;
  if (c != (newPassword?.trim() ?? '')) return '两次输入的密码不一致'.tr;
  return null;
}

/// 校验手机号
String? validatePhone(String? value) {
  final v = value?.trim() ?? '';
  if (v.isEmpty) return '请输入手机号'.tr;
  if (!_phonePattern.hasMatch(v)) return '请输入有效的手机号'.tr;
  return null;
}
