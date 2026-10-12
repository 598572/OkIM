import 'package:flutter/material.dart';

/// OkIM 设计令牌（第七章 UI 底座，分片 0）。
///
/// 唯一权威：docs/design/ch07-design-system.md（§1 设计令牌 + §3 Flutter 映射）。
/// 纪律（文档 §4.2）：代码中禁止出现裸 hex，一律引用本文件常量；
/// 换主色只改 [OkColors.primary] 一个常量，全套自动适配。
abstract final class OkColors {
  // 品牌主色阶（文档 §1.1 品牌色阶）
  static const primary = Color(0xFF07C160); // --ds-primary 主按钮/Tab选中/开关
  static const primaryPress = Color(0xFF06AD56); // --ds-primary-press 按下态
  static const primaryDeep = Color(0xFF05A14E); // --ds-primary-deep Active/深色场景
  static const primarySoft = Color(0xFFEBF7F0); // --ds-primary-soft 选中行背景
  static const primaryDisabled = Color(0xFFB2E8C8); // --ds-primary-disabled 禁用底

  // 功能色（文档 §1.1）
  static const danger = Color(0xFFFA5151); // --ds-danger 删除/退出/未读角标
  static const warning = Color(0xFFFA9D3B); // --ds-warning 警示/草稿
  static const success = primary; // --ds-success 成功即主色语义（与 primary 同源）

  // 中性色（文档 §1.1 语义令牌速查）
  static const bgPage = Color(0xFFF7F7F7); // --ds-bg-page 页面背景
  static const bgNav = Color(0xFFF7F7F7); // --ds-bg-nav 导航栏/输入栏背景
  static const bgChat = Color(0xFFEDEDED); // --ds-bg-chat 聊天页背景
  static const bgPress = Color(0xFFF2F2F2); // --ds-bg-press 列表项按下态
  static const surface = Color(0xFFFFFFFF); // --ds-surface 卡片/弹窗/气泡
  static const divider = Color(0xFFE5E5E5); // --ds-divider 分割线/hairline
  static const dividerStrong = Color(0xFFD8D8D8); // --ds-divider-strong 强分割线/描边

  static const textPrimary = Color(0xFF1A1A1A); // --ds-text-1 主文字
  static const textSecondary = Color(0xFF888888); // --ds-text-2 次级文字
  static const textTertiary = Color(0xFFB2B2B2); // --ds-text-3 三级文字/占位
  static const textInverse = Color(0xFFFFFFFF); // --ds-text-inverse 深底上的白字
  static const tabInactive = Color(0xFF9A9A9A); // --ds-tab-inactive Tab 未选中

  // --ds-toast-bg rgba(0,0,0,.78)：0.78*255≈199 → 0xC7
  static const toastBg = Color(0xC7000000);

  // 气泡（文档 §2.5：对方白底深字，自己浅绿底深字）
  static const bubbleSent = Color(0xFF95EC69); // --ds-bubble-sent 自己气泡
  static const bubbleRecv = Color(0xFFFFFFFF); // --ds-bubble-recv 对方气泡

  // 头像彩底 6 色板（文档 §1.1）：无图头像低饱和彩底，按昵称 hash 稳定取色
  static const avatarColors = <Color>[
    Color(0xFF7DA6E0),
    Color(0xFFF0A870),
    Color(0xFF7FCB9A),
    Color(0xFFEE95A0),
    Color(0xFFA99BE8),
    Color(0xFF6FC7C0),
  ];

  // 功能图标派生色（原型 ch07-okim-prototype.html 的 oklch 派生色，近似 hex）：
  // 发现页 7 入口彩色图标块 + 「刚刚」new 标记 + 失败态 glyph 底
  static const accentTeal = Color(0xFF4FA9A8); // --ds-teal oklch(0.63 0.10 195)
  static const accentIndigo = Color(0xFF8A7BE3); // --ds-indigo oklch(0.57 0.15 280)
  static const accentBlue = Color(0xFF5B8DEF); // --ds-blue oklch(0.62 0.16 259)
  static const accentPurple = Color(0xFFA98BE8); // --ds-purple oklch(0.60 0.14 305)
  static const warningInk = Color(0xFFC97F2B); // --ds-warning-ink oklch(0.55 0.12 55)（白底小字对比度档）
  static const dangerSoft = Color(0x1AFA5151); // --ds-danger-soft danger 10% 透明（失败态 glyph 底）
  // 功能图标派生色（设计稿 --ds-*，OKLCH 折算 hex）
  static const blue = Color(0xFF4684E5); // --ds-blue oklch(0.62 0.16 259)
  static const gold = Color(0xFFBF8532); // --ds-gold oklch(0.66 0.12 72)
  static const teal = Color(0xFF229C9C); // --ds-teal oklch(0.63 0.10 195)
  static const purple = Color(0xFF9468C2); // --ds-purple oklch(0.60 0.14 305)
  static const pink = Color(0xFFD4558E); // --ds-pink oklch(0.63 0.17 355)
  static const pinkSoft = Color(0x1FD4558E); // pink 12% 透明（装扮中心图标底，照稿 --ds-pink-soft）
  static const indigo = Color(0xFF6869CD); // --ds-indigo oklch(0.57 0.15 280)

  // 文字用深一档色（白底小字 ≥ 4.5:1 对比度）
  static const primaryInk = Color(0xFF007129); // --ds-primary-ink oklch(0.47 0.15 151)
  static const blueInk = Color(0xFF1B59B6); // --ds-blue-ink oklch(0.48 0.16 259)

  // core 分片图标别名（与上方裸名同值，历史分片命名，收敛时统一）
  static const iconBlue = Color(0xFF4684E5); // --ds-blue oklch(0.62 0.16 259)
  static const iconGold = Color(0xFFBF8532); // --ds-gold oklch(0.66 0.12 72)
  static const iconTeal = Color(0xFF229C9C); // --ds-teal oklch(0.63 0.10 195)
  static const iconPurple = Color(0xFF9468C2); // --ds-purple oklch(0.60 0.14 305)
  static const iconPink = Color(0xFFD4558E); // --ds-pink oklch(0.63 0.17 355)
  static const iconIndigo = Color(0xFF6869CD); // --ds-indigo oklch(0.57 0.15 280)
}

/// 间距体系（文档 §1.3，8pt 网格）：--ds-sp-*
abstract final class OkSpacing {
  static const s2 = 2.0; // 图标与文字微调（扩展）
  static const s4 = 4.0; // 紧凑内边距
  static const s8 = 8.0; // 组件内边距/图标间距
  static const s12 = 12.0; // 卡片/气泡内边距
  static const s16 = 16.0; // 页面横向留白/弹窗内边距
  static const s24 = 24.0; // 区块间距/列表垂直间距
  static const s32 = 32.0; // 大区块间距（扩展）
  static const s48 = 48.0; // 空态间距（扩展）
}

/// 圆角体系（文档 §1.4 + 原型 .n-act/.fchip 等按钮圆角）：--ds-r-*
abstract final class OkRadius {
  static const r4 = 4.0; // 输入框/小标签/气泡尾部角
  static const r6 = 6.0; // 小按钮（打招呼按钮/筛选 chip，原型 .n-act/.fchip）
  static const r8 = 8.0; // 按钮/圆角方头像/气泡主圆角/列表卡片
  static const r12 = 12.0; // 大卡片/浮层/图片卡片
  static const r16 = 16.0; // 居中弹窗/底部菜单上角
  static const pill = 999.0; // 圆形头像/开关/角标/Toast/胶囊
}

/// 字体层级（文档 §1.2）：六级字号 + 行高（px 折算 height 倍数）
abstract final class OkTextStyles {
  /// 大标题 Display L：22 / 行高 30 / w600（空态标题、大弹窗标题）
  static const display = TextStyle(
    fontSize: 22,
    height: 30 / 22,
    fontWeight: FontWeight.w600,
    color: OkColors.textPrimary,
  );

  /// 标题 Title M：17 / 行高 24 / w600（导航栏标题、气泡正文）
  static const title = TextStyle(
    fontSize: 17,
    height: 24 / 17,
    fontWeight: FontWeight.w600,
    color: OkColors.textPrimary,
  );

  /// 正文 Body：16 / 行高 24 / w400（弹窗内容、输入文本）
  static const body = TextStyle(
    fontSize: 16,
    height: 24 / 16,
    fontWeight: FontWeight.w400,
    color: OkColors.textPrimary,
  );

  /// 次级 Secondary：14 / 行高 20 / w400（表单 label、次级内容）
  static const secondary = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w400,
    color: OkColors.textSecondary,
  );

  /// 辅助 Caption：12 / 行高 17 / w400（时间戳、摘要）
  static const caption = TextStyle(
    fontSize: 12,
    height: 17 / 12,
    fontWeight: FontWeight.w400,
    color: OkColors.textSecondary,
  );

  /// 微标签 Micro：10 / 行高 14 / w500（Tab label、角标、Badge）
  static const micro = TextStyle(
    fontSize: 10,
    height: 14 / 10,
    fontWeight: FontWeight.w500,
    color: OkColors.textTertiary,
  );
}
