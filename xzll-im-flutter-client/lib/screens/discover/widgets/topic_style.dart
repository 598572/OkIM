import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 话题广场共享小件（片 3 照稿 .tp-img / .tp-tag）。

/// 渐变占位图（照稿 .tp-img：150 高 r10、#xx 图片、av-5→av-6 渐变）
class TopicGradientImage extends StatelessWidget {
  const TopicGradientImage({super.key, required this.label, this.height = 150});

  final String label;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(OkRadius.r12 - 2),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [OkColors.avatarColors[4], OkColors.avatarColors[5]],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        '#$label 图片',
        style: const TextStyle(fontSize: 14, color: OkColors.textInverse),
      ),
    );
  }
}

/// #话题 tag 胶囊（照稿 .tp-tag：11px primaryInk + primarySoft 底 + 999 圆角）
class TopicTag extends StatelessWidget {
  const TopicTag({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: OkColors.primarySoft,
        borderRadius: BorderRadius.circular(OkRadius.pill),
      ),
      child: Text(
        '#$label',
        style: const TextStyle(fontSize: 11, color: OkColors.primaryInk),
      ),
    );
  }
}

/// 分类筛选 chip（照稿 .fchip：26 高胶囊，选中主色底白字）
class FilterChipButton extends StatelessWidget {
  const FilterChipButton({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
  });

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? OkColors.primary : OkColors.surface,
          borderRadius: BorderRadius.circular(OkRadius.pill),
          border: on ? null : Border.all(color: OkColors.divider, width: 0.5),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: on ? OkColors.textInverse : OkColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
