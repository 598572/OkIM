import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 页面四态（照稿 .screen[data-state]：loading / empty / normal / failed）。
///
/// 用法：列表页 body 直接包
/// ```dart
/// OkPageStates(
///   state: ctrl.state,
///   skeletonRows: 8,
///   empty: OkEmptyData(title: '暂无会话', subtitle: '和朋友打个招呼，开始聊天吧', ctaLabel: '发起聊天', onCta: ...),
///   onRetry: ctrl.reload,
///   child: ListView(...),
/// )
/// ```
enum OkPageState { loading, empty, normal, failed }

/// 空态数据（标题 + 副文 + CTA；插画先用 Icon 场景占位，留 [illustration] 插画参数）
class OkEmptyData {
  const OkEmptyData({
    required this.title,
    this.subtitle,
    this.ctaLabel,
    this.onCta,
    this.illustration,
    this.icon = Icons.chat_bubble_outline,
  });

  final String title;
  final String? subtitle;
  final String? ctaLabel;
  final VoidCallback? onCta;
  /// 空态插画（104x104 圆底 glyph，见稿 .ok-empty .glyph）；为空时用 [icon] 占位
  final Widget? illustration;
  final IconData icon;
}

class OkPageStates extends StatelessWidget {
  const OkPageStates({
    super.key,
    required this.state,
    required this.child,
    this.skeletonRows = 6,
    this.skeletonAvatarSize = 40,
    this.empty,
    this.failedTitle,
    this.failedSubtitle,
    this.retryLabel,
    this.onRetry,
  });

  final OkPageState state;
  final Widget child;
  final int skeletonRows;
  final double skeletonAvatarSize;
  final OkEmptyData? empty;
  final String? failedTitle;
  final String? failedSubtitle;
  final String? retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    switch (state) {
      case OkPageState.loading:
        return OkSkeletonList(rows: skeletonRows, avatarSize: skeletonAvatarSize);
      case OkPageState.empty:
        final e = empty ?? OkEmptyData(title: '暂无内容'.tr);
        return OkStateView(
          icon: e.icon,
          illustration: e.illustration,
          title: e.title,
          subtitle: e.subtitle,
          glyphBg: OkColors.bgPress,
          iconColor: OkColors.textTertiary,
          ctaLabel: e.ctaLabel,
          onCta: e.onCta,
        );
      case OkPageState.failed:
        return OkStateView(
          icon: Icons.wifi_off_outlined,
          illustration: null,
          title: failedTitle ?? '网络连接失败'.tr,
          subtitle: failedSubtitle ?? '请检查网络设置后重试'.tr,
          glyphBg: OkColors.dangerSoft,
          iconColor: OkColors.danger,
          ctaLabel: retryLabel ?? '重新加载'.tr,
          onCta: onRetry,
        );
      case OkPageState.normal:
        return child;
    }
  }
}

/// 骨架屏单块（照稿 .skel：bgPress 底 + r8 + shimmer 1.3s 高光扫过）
class _SkelBlock extends StatefulWidget {
  const _SkelBlock({this.width, required this.height, this.circle = false});

  final double? width;
  final double height;
  final bool circle;

  @override
  State<_SkelBlock> createState() => _SkelBlockState();
}

class _SkelBlockState extends State<_SkelBlock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _shimmer,
      builder: (context, _) {
        // 高光带：-100% → 100%（照稿 keyframes shimmer）
        final dx = (_shimmer.value * 2 - 1) * (widget.width ?? 120);
        return Container(
          width: widget.width,
          height: widget.height,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: OkColors.bgPress,
            borderRadius:
                widget.circle ? null : BorderRadius.circular(OkRadius.r8),
            shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
          ),
          child: Transform.translate(
            offset: Offset(dx, 0),
            child: Container(
              width: (widget.width ?? 120) * 0.6,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Colors.transparent, Color(0xB3FFFFFF), Colors.transparent],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 列表形骨架屏（照稿 skeletonRows：圆形头像 40/48 + 13px 双行 55%/80%）
class OkSkeletonList extends StatelessWidget {
  const OkSkeletonList({super.key, this.rows = 6, this.avatarSize = 40});

  final int rows;
  final double avatarSize;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: rows,
      physics: const NeverScrollableScrollPhysics(),
      itemBuilder: (context, i) => Container(
        padding: EdgeInsets.symmetric(
          horizontal: OkSpacing.s16,
          vertical: OkSpacing.s12,
        ),
        decoration: BoxDecoration(
          color: OkColors.surface,
          border: i > 0
              ? const Border(
                  top: BorderSide(color: OkColors.divider, width: 0.5))
              : null,
        ),
        child: Row(
          children: [
            _SkelBlock(width: avatarSize, height: avatarSize, circle: true),
            const SizedBox(width: OkSpacing.s12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SkelBlock(width: 200, height: 13),
                  SizedBox(height: OkSpacing.s8),
                  _SkelBlock(width: 290, height: 13),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空态/失败态通用视图（照稿 .ok-empty：104 圆 glyph + 17 标题 + 13 副文 + 主色 L 按钮）
class OkStateView extends StatelessWidget {
  const OkStateView({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.illustration,
    this.glyphBg = OkColors.bgPress,
    this.iconColor = OkColors.textTertiary,
    this.ctaLabel,
    this.onCta,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? illustration;
  final Color glyphBg;
  final Color iconColor;
  final String? ctaLabel;
  final VoidCallback? onCta;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: OkSpacing.s24, vertical: OkSpacing.s32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(color: glyphBg, shape: BoxShape.circle),
              clipBehavior: Clip.antiAlias,
              alignment: Alignment.center,
              child: illustration ??
                  Icon(icon, size: 64, color: iconColor),
            ),
            const SizedBox(height: 18),
            Text(title, style: OkTextStyles.title),
            if (subtitle != null) ...[
              const SizedBox(height: OkSpacing.s8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: OkTextStyles.caption.copyWith(fontSize: 13),
                ),
              ),
            ],
            if (ctaLabel != null && onCta != null) ...[
              const SizedBox(height: 20),
              _CtaButton(label: ctaLabel!, onTap: onCta!),
            ],
          ],
        ),
      ),
    );
  }
}

/// 主色 L 按钮（照稿 .ok-btn.primary.l：44px 高 r8 w600）
class _CtaButton extends StatelessWidget {
  const _CtaButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.primary,
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          alignment: Alignment.center,
          child: Text(
            label,
            style: OkTextStyles.body.copyWith(
              fontWeight: FontWeight.w600,
              color: OkColors.textInverse,
            ),
          ),
        ),
      ),
    );
  }
}
