import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// 完整空态组件（设计系统 §2.9 + 原型 .ok-empty，照稿唯一权威）。
///
/// 配方：64dp 灰 glyph 置于 104dp 浅灰圆底（--ds-bg-press），
/// 标题 17/600（--ds-text-1），副文案 13（--ds-text-2，≤2 行），
/// 可选 44dp 主按钮（--ds-primary）。
/// 失败态（[isError]）：glyph 底换 --ds-danger-soft、图标换 --ds-danger，
/// 标题「加载失败」+ 副文案 + 「重试」主按钮（设计系统 §2.11）。
class OkEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionText;
  final VoidCallback? onAction;
  final bool isError;

  const OkEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actionText,
    this.onAction,
    this.isError = false,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: OkSpacing.s24,
          vertical: OkSpacing.s32,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(
                color: isError ? OkColors.dangerSoft : OkColors.bgPress,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 64,
                color: isError ? OkColors.danger : OkColors.textTertiary,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              style: OkTextStyles.title,
              textAlign: TextAlign.center,
            ),
            if (subtitle != null) ...[
              const SizedBox(height: OkSpacing.s8),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: OkColors.textSecondary,
                ),
              ),
            ],
            if (actionText != null && onAction != null) ...[
              const SizedBox(height: 20),
              SizedBox(
                height: 44,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: OkColors.primary,
                    foregroundColor: OkColors.textInverse,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(OkRadius.r8),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: onAction,
                  child: Text(actionText!),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
