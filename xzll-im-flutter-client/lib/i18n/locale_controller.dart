import 'package:flutter/material.dart' show Locale;
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_translations.dart';

/// 语言控制器（走查12项#2）：选择持久化（SharedPreferences `app_locale`）+
/// `Get.updateLocale` 立即生效（无需重启）。注册于 main.initServices，
/// 首帧前 `ensureLoaded` 保证冷启动即用已选语言。
class LocaleController extends GetxController {
  static const String _localeKey = 'app_locale';

  /// 当前语言（默认简体中文；未做过选择时不上报系统语言，行为可预期）
  final Rx<Locale> locale = AppTranslations.zhCN.obs;

  bool _loaded = false;

  /// 冷启动读取持久化语言（main.initServices await，保证 GetMaterialApp
  /// 首帧拿到正确 locale）
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_localeKey);
    final restored = AppTranslations.localeOfTag(saved);
    if (restored != null) locale.value = restored;
    _loaded = true;
  }

  /// 切换语言：立即生效 + 持久化（重启后保持）
  Future<void> change(Locale target) async {
    locale.value = target;
    Get.updateLocale(target);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_localeKey, AppTranslations.tagOf(target));
  }

  /// 当前语言的显示名（语言 sheet cell 回显；controller 未注册时由调用方兜底）
  String get displayName =>
      AppTranslations
          .languageNames[AppTranslations.supportedLocales.indexOf(locale.value)];
}
