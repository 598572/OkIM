import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// 全局主题：全部颜色/分割线/圆角引用 OkColors/OkRadius（设计令牌，分片 0）。
///
/// 权威：docs/design/ch07-design-system.md。规则（文档 §4.2）：禁止裸 hex。
/// AppBar 统一规范：浅灰底 #F7F7F7（--ds-bg-nav）+ 黑字（--ds-text-1），
/// 微信绿主色保留为 ColorScheme.primary（--ds-primary）。
class AppTheme {
  static ThemeData lightTheme = ThemeData(
    brightness: Brightness.light,
    primaryColor: OkColors.primary, // --ds-primary 微信绿主色
    colorScheme: const ColorScheme.light(
      primary: OkColors.primary,
      secondary: Color(0xFF333333), // 无对应令牌（文档未定义 secondary），保留
      surface: OkColors.surface, // --ds-surface
      onSurface: OkColors.textPrimary, // --ds-text-1
    ),
    scaffoldBackgroundColor: OkColors.bgPage, // --ds-bg-page 页面背景
    appBarTheme: const AppBarTheme(
      backgroundColor: OkColors.bgNav, // --ds-bg-nav 统一浅灰底
      foregroundColor: OkColors.textPrimary, // --ds-text-1 统一黑字
      elevation: 0,
    ),
    cardColor: OkColors.surface, // --ds-surface
    dividerColor: OkColors.divider, // --ds-divider
    hintColor: OkColors.textTertiary, // --ds-text-3 占位文字
    // 输入框：白底 + r-4 圆角（--ds-r-4）
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: OkColors.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(OkRadius.r4)),
        borderSide: BorderSide.none,
      ),
    ),
    // 底部导航：选中 primary / 未选中 tab-inactive（--ds-tab-inactive）
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: OkColors.bgNav,
      selectedItemColor: OkColors.primary,
      unselectedItemColor: OkColors.tabInactive,
    ),
  );

  static ThemeData darkTheme = ThemeData(
    brightness: Brightness.dark,
    primaryColor: OkColors.primary, // --ds-primary 微信绿主色（暗黑模式同样保留）
    // 暗黑主题暂无设计令牌（文档仅定义浅色体系），dark 专属色保留原值
    colorScheme: const ColorScheme.dark(
      primary: OkColors.primary,
      secondary: Color(0xFFB0B0B0),
      surface: Color(0xFF1E1E1E),
      onSurface: Color(0xFFE0E0E0),
    ),
    scaffoldBackgroundColor: const Color(0xFF111111),
    // AppBar 统一规范：浅灰底黑字（与 lightTheme 一致）
    appBarTheme: const AppBarTheme(
      backgroundColor: OkColors.bgNav, // --ds-bg-nav
      foregroundColor: OkColors.textPrimary, // --ds-text-1
      elevation: 0,
    ),
    cardColor: const Color(0xFF2C2C2C),
    dividerColor: const Color(0xFF3A3A3A),
    hintColor: const Color(0xFF666666),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Color(0xFF2C2C2C),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(OkRadius.r4)), // --ds-r-4
        borderSide: BorderSide.none,
      ),
    ),
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: Color(0xFF1E1E1E),
      selectedItemColor: OkColors.primary,
      unselectedItemColor: Color(0xFF666666),
    ),
  );
}
