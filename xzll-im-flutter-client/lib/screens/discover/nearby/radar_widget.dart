import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/radar_config.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 附近的人雷达（片 3 照稿 .radar）：
/// 148px 圆 + 三圈同心圆网格 + 90° 扫描扇形 2.6s 线性旋转 +
/// 3 个 blip 错峰脉冲（各自周期控制器）+ 中心深主色点。
///
/// 周期控制器随 State dispose 销毁；widget test 结束前 pumpWidget(SizedBox()) 即回收。
class NearbyRadar extends StatefulWidget {
  const NearbyRadar({super.key, this.size = radarSize});

  final double size;

  @override
  State<NearbyRadar> createState() => _NearbyRadarState();
}

class _NearbyRadarState extends State<NearbyRadar>
    with TickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: radarSweepPeriod,
  )..repeat();

  late final List<AnimationController> _blips = [
    for (final spec in radarBlips)
      AnimationController(
        vsync: this,
        duration: spec.period,
        // 循环脉冲（照稿 animation:blip Ns ease-in-out infinite）
      )..repeat(reverse: true),
  ];

  @override
  void initState() {
    super.initState();
    // 错峰延迟（照稿 .blip.b/.c 的 delay）
    for (var i = 0; i < radarBlips.length; i++) {
      final delay = radarBlips[i].delay;
      if (delay > Duration.zero) {
        Future.delayed(delay, () {
          if (mounted) _blips[i].forward(from: 0);
        });
      }
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    for (final b in _blips) {
      b.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.size / radarSize;
    return Container(
      width: widget.size,
      height: widget.size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: OkColors.bgPage,
        shape: BoxShape.circle,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 同心圆网格（三圈 divider 色细环）
          for (final r in radarRings)
            Positioned.fill(
              child: CustomPaint(
                painter: _RingPainter(radius: r * scale),
              ),
            ),
          // 扫描扇形：90° 主色渐变扇，2.6s 线性旋转
          Positioned.fill(
            child: RotationTransition(
              turns: _sweep,
              child: CustomPaint(painter: _SweepPainter()),
            ),
          ),
          // 3 个 blip：主色点 + 18% 光晕，错峰脉冲（opacity .4→1 + scale 1→1.35）
          for (var i = 0; i < radarBlips.length; i++)
            Positioned(
              top: radarBlips[i].top * scale,
              left: radarBlips[i].left * scale,
              child: FadeTransition(
                opacity: Tween(begin: 0.4, end: 1.0)
                    .animate(CurvedAnimation(parent: _blips[i], curve: Curves.easeInOut)),
                child: ScaleTransition(
                  scale: Tween(begin: 1.0, end: 1.35)
                      .animate(CurvedAnimation(parent: _blips[i], curve: Curves.easeInOut)),
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: OkColors.primary,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: OkColors.primary.withValues(alpha: 0.18),
                          spreadRadius: 4,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // 中心点（照稿 .dotc：8px primaryDeep）
          Center(
            child: Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: OkColors.primaryDeep,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 同心圆细环（照稿 radial-gradient divider 环）
class _RingPainter extends CustomPainter {
  _RingPainter({required this.radius});

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = OkColors.divider;
    canvas.drawCircle(size.center(Offset.zero), radius, paint);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.radius != radius;
}

/// 90° 扫描扇形（照稿 conic-gradient：主色 36% → 透明 90°）
class _SweepPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: center, radius: size.width / 2);
    final sweep = radarSweepAngle * math.pi / 180;
    final sector = Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(rect, 0, sweep, false)
      ..close();
    final paint = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: sweep,
        colors: [
          OkColors.primary.withValues(alpha: 0.0),
          OkColors.primary.withValues(alpha: 0.36),
        ],
      ).createShader(rect)
      ..isAntiAlias = true;
    canvas.drawPath(sector, paint);
  }

  @override
  bool shouldRepaint(_SweepPainter old) => false;
}
