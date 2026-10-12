import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 令牌底座测试（分片 0）：
/// OkColors/OkSpacing/OkRadius/OkTextStyles 的值必须逐项对齐
/// docs/design/ch07-design-system.md（唯一权威），后续 UI 分片全部引用本层。
void main() {
  group('OkColors 对齐 ch07-design-system.md §1.1', () {
    test('品牌主色阶（--ds-primary 系列）', () {
      expect(OkColors.primary, const Color(0xFF07C160));
      expect(OkColors.primaryPress, const Color(0xFF06AD56));
      expect(OkColors.primaryDeep, const Color(0xFF05A14E));
      expect(OkColors.primarySoft, const Color(0xFFEBF7F0));
      expect(OkColors.primaryDisabled, const Color(0xFFB2E8C8));
    });

    test('功能色（--ds-success 与 primary 同源）', () {
      expect(OkColors.danger, const Color(0xFFFA5151));
      expect(OkColors.warning, const Color(0xFFFA9D3B));
      expect(OkColors.success, OkColors.primary);
    });

    test('中性色语义令牌（bg / surface / divider）', () {
      expect(OkColors.bgPage, const Color(0xFFF7F7F7));
      expect(OkColors.bgNav, const Color(0xFFF7F7F7));
      expect(OkColors.bgChat, const Color(0xFFEDEDED));
      expect(OkColors.bgPress, const Color(0xFFF2F2F2));
      expect(OkColors.surface, const Color(0xFFFFFFFF));
      expect(OkColors.divider, const Color(0xFFE5E5E5));
      expect(OkColors.dividerStrong, const Color(0xFFD8D8D8));
    });

    test('文字色三级 + 反色 + tab 未选中 + toast 底', () {
      expect(OkColors.textPrimary, const Color(0xFF1A1A1A));
      expect(OkColors.textSecondary, const Color(0xFF888888));
      expect(OkColors.textTertiary, const Color(0xFFB2B2B2));
      expect(OkColors.textInverse, const Color(0xFFFFFFFF));
      expect(OkColors.tabInactive, const Color(0xFF9A9A9A));
      // --ds-toast-bg rgba(0,0,0,.78)：alpha 199/255 ≈ 0.78
      expect(OkColors.toastBg.a, closeTo(0.78, 0.01));
      expect(OkColors.toastBg.r, 0.0);
    });

    test('气泡色（--ds-bubble-sent #95EC69）+ 头像彩底 6 色板', () {
      expect(OkColors.bubbleSent, const Color(0xFF95EC69));
      expect(OkColors.bubbleRecv, const Color(0xFFFFFFFF));
      expect(OkColors.avatarColors, const [
        Color(0xFF7DA6E0),
        Color(0xFFF0A870),
        Color(0xFF7FCB9A),
        Color(0xFFEE95A0),
        Color(0xFFA99BE8),
        Color(0xFF6FC7C0),
      ]);
    });

    test('功能图标派生色（原型 --ds-teal/--ds-indigo/--ds-blue/--ds-purple/--ds-warning-ink/--ds-danger-soft）', () {
      expect(OkColors.accentTeal, const Color(0xFF4FA9A8));
      expect(OkColors.accentIndigo, const Color(0xFF8A7BE3));
      expect(OkColors.accentBlue, const Color(0xFF5B8DEF));
      expect(OkColors.accentPurple, const Color(0xFFA98BE8));
      expect(OkColors.warningInk, const Color(0xFFC97F2B));
      // --ds-danger-soft = danger 10% 透明（alpha 26/255 ≈ 0.1）
      expect(OkColors.dangerSoft, const Color(0x1AFA5151));
    });
  });

  group('OkSpacing / OkRadius / OkTextStyles', () {
    test('间距 8pt 网格（--ds-sp-*）', () {
      expect(OkSpacing.s2, 2.0);
      expect(OkSpacing.s4, 4.0);
      expect(OkSpacing.s8, 8.0);
      expect(OkSpacing.s12, 12.0);
      expect(OkSpacing.s16, 16.0);
      expect(OkSpacing.s24, 24.0);
      expect(OkSpacing.s32, 32.0);
      expect(OkSpacing.s48, 48.0);
    });

    test('圆角（--ds-r-*，pill=999）', () {
      expect(OkRadius.r4, 4.0);
      expect(OkRadius.r6, 6.0);
      expect(OkRadius.r8, 8.0);
      expect(OkRadius.r12, 12.0);
      expect(OkRadius.r16, 16.0);
      expect(OkRadius.pill, 999.0);
    });

    test('六级字号 + 行高（22/30、17/24、16/24、14/20、12/17、10/14）', () {
      expect(OkTextStyles.display.fontSize, 22);
      expect(OkTextStyles.display.height, 30 / 22);
      expect(OkTextStyles.display.fontWeight, FontWeight.w600);

      expect(OkTextStyles.title.fontSize, 17);
      expect(OkTextStyles.title.height, 24 / 17);
      expect(OkTextStyles.title.fontWeight, FontWeight.w600);

      expect(OkTextStyles.body.fontSize, 16);
      expect(OkTextStyles.body.height, 24 / 16);
      expect(OkTextStyles.body.fontWeight, FontWeight.w400);

      expect(OkTextStyles.secondary.fontSize, 14);
      expect(OkTextStyles.secondary.height, 20 / 14);

      expect(OkTextStyles.caption.fontSize, 12);
      expect(OkTextStyles.caption.height, 17 / 12);

      expect(OkTextStyles.micro.fontSize, 10);
      expect(OkTextStyles.micro.height, 14 / 10);
      expect(OkTextStyles.micro.fontWeight, FontWeight.w500);
    });
  });
}
