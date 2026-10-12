import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 字母索引条（CH7W-037，微信一致：右缘竖排、小号灰字）。
class LetterIndexBar extends StatelessWidget {
  const LetterIndexBar({
    super.key,
    required this.letters,
    required this.onTap,
  });

  final List<String> letters;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s4, vertical: OkSpacing.s8),
        decoration: BoxDecoration(
          color: OkColors.bgPage.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(OkRadius.pill),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final l in letters)
              InkWell(
                onTap: () => onTap(l),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: OkSpacing.s4, vertical: 1),
                  child: Text(
                    l,
                    style: OkTextStyles.caption.copyWith(
                        fontSize: 11, color: OkColors.textSecondary),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
