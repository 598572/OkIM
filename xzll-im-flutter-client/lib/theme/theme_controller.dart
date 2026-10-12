import 'dart:convert';

import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'app_tokens.dart';

/// 气泡皮肤（装扮中心 DECO_SKINS，4 款）。
///
/// 色值对齐设计稿：green #95EC69（即 --ds-bubble-sent）；
/// blue/purple/dark 由 OKLCH 近似折算：
/// blue oklch(0.84 0.09 230)→#B8DBFF、purple oklch(0.87 0.06 302)→#E4D6F5、
/// dark oklch(0.3 0.03 262)→#3A3A4A（深底配白字）。
enum BubbleSkin {
  green('green', Color(0xFF95EC69), OkColors.textPrimary),
  blue('blue', Color(0xFFB8DBFF), OkColors.textPrimary),
  purple('purple', Color(0xFFE4D6F5), OkColors.textPrimary),
  dark('dark', Color(0xFF3A3A4A), Colors.white);

  const BubbleSkin(this.id, this.bubbleColor, this.textColor);

  /// 持久化标识（okim_deco JSON 的 skin 字段值）
  final String id;

  /// 自己气泡底色
  final Color bubbleColor;

  /// 自己气泡文字色（dark 皮肤白字，其余深字）
  final Color textColor;
}

/// 聊天背景（装扮中心 4 款）。
enum ChatBg {
  def('def', OkColors.bgChat), // 默认 = --ds-bg-chat #EDEDED
  mint('mint', Color(0xFFE4F2E9)),
  sand('sand', Color(0xFFF2EBDD)),
  mist('mist', Color(0xFFE6EEF5));

  const ChatBg(this.id, this.color);

  /// 持久化标识（okim_deco JSON 中的 bg 值）
  final String id;
  final Color color;
}

class ThemeController extends GetxController {
  static const String _themeKey = 'dark_mode';

  /// 换肤持久化 key：JSON 结构为 {"skin": 皮肤id, "bg": 背景id}
  static const String _decoKey = 'okim_deco';

  final Rx<ThemeMode> themeMode = ThemeMode.system.obs;

  /// 气泡皮肤（默认 green，--ds-bubble-sent 色）
  final Rx<BubbleSkin> skin = BubbleSkin.green.obs;

  /// 聊天背景（默认 def，--ds-bg-chat 色）
  final Rx<ChatBg> bg = ChatBg.def.obs;

  bool get isDarkMode => themeMode.value == ThemeMode.dark;

  /// 自己气泡底色（GetX 响应式：Obx/ever 监听 skin 即时生效）
  Color get sentBubbleColor => skin.value.bubbleColor;

  /// 自己气泡文字色（dark 皮肤配白字，其余深字）
  Color get sentBubbleTextColor => skin.value.textColor;

  /// 聊天页背景色（GetX 响应式：Obx/ever 监听 bg 即时生效）
  Color get chatBackgroundColor => bg.value.color;

  @override
  void onInit() {
    super.onInit();
    _loadTheme();
    _loadDeco();
  }

  void _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final savedTheme = prefs.getString(_themeKey);
    if (savedTheme == 'dark') {
      themeMode.value = ThemeMode.dark;
    } else if (savedTheme == 'light') {
      themeMode.value = ThemeMode.light;
    } else {
      themeMode.value = ThemeMode.system;
    }
  }

  /// 启动时读回换肤设置；JSON 损坏/未知值一律回退默认，不阻塞启动。
  void _loadDeco() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_decoKey);
      if (raw == null) return;
      final map = jsonDecode(raw);
      if (map is! Map) return;
      skin.value = BubbleSkin.values.firstWhere(
        (e) => e.id == map['skin'],
        orElse: () => BubbleSkin.green,
      );
      bg.value = ChatBg.values.firstWhere(
        (e) => e.id == map['bg'],
        orElse: () => ChatBg.def,
      );
    } catch (e) {
      // 解析失败保持默认 skin=green/bg=def
      debugPrint('okim_deco 解析失败，回退默认装扮: $e');
    }
  }

  void _persistDeco() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _decoKey,
      jsonEncode({'skin': skin.value.id, 'bg': bg.value.id}),
    );
  }

  /// 切换气泡皮肤：即时生效（Rx）+ 持久化
  void setSkin(BubbleSkin value) {
    skin.value = value;
    _persistDeco();
  }

  /// 切换聊天背景：即时生效（Rx）+ 持久化
  void setBg(ChatBg value) {
    bg.value = value;
    _persistDeco();
  }

  void setThemeMode(ThemeMode mode) async {
    themeMode.value = mode;
    final prefs = await SharedPreferences.getInstance();
    String value = mode == ThemeMode.dark ? 'dark' : mode == ThemeMode.light ? 'light' : 'system';
    await prefs.setString(_themeKey, value);
    Get.changeThemeMode(mode);
  }

  void toggleDarkMode() {
    if (themeMode.value == ThemeMode.dark) {
      setThemeMode(ThemeMode.light);
    } else {
      setThemeMode(ThemeMode.dark);
    }
  }
}
