import 'dart:math';
import 'package:flutter/material.dart';

/// 语音播放时的动态声波动画条
/// 播放中时波形高度持续波动，停止时回到静态高度
class VoiceWaveBar extends StatefulWidget {
  final int barCount;
  final bool isPlaying;
  final Color activeColor;
  final Color inactiveColor;
  final double maxWidth;
  final double barWidth;
  final double spacing;

  const VoiceWaveBar({
    super.key,
    this.barCount = 5,
    required this.isPlaying,
    required this.activeColor,
    required this.inactiveColor,
    this.maxWidth = 80,
    this.barWidth = 3,
    this.spacing = 3,
  });

  @override
  State<VoiceWaveBar> createState() => _VoiceWaveBarState();
}

class _VoiceWaveBarState extends State<VoiceWaveBar>
    with TickerProviderStateMixin {
  late AnimationController _controller;
  late List<double> _baseHeights;
  late List<double> _phaseOffsets;

  @override
  void initState() {
    super.initState();
    // 每根条的随机基准高度和相位偏移（用 index 保证确定性）
    _baseHeights = List.generate(widget.barCount, (i) => 8.0 + (i * 5.0) % 14);
    _phaseOffsets = List.generate(widget.barCount, (i) => i * 0.8);

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );

    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant VoiceWaveBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isPlaying && _controller.isAnimating) {
      _controller.stop();
      // 回到静态位置
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return SizedBox(
          // 固定高度（= clamp 上限 28）：动画只改 bar 内部高度、不改 widget 尺寸，
          // 避免播放/暂停切换及动画帧改变气泡高度 → 聊天列表整页跳动。
          width: widget.maxWidth,
          height: 28,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(widget.barCount, (i) {
              final double h;
              if (widget.isPlaying) {
                // 正弦波动画：每根条的相位不同，产生波浪效果
                final t = _controller.value * 2 * pi;
                final wave = sin(t + _phaseOffsets[i]);
                h = _baseHeights[i] + wave * 8.0;
              } else {
                h = _baseHeights[i];
              }
              return Container(
                width: widget.barWidth,
                height: h.clamp(4.0, 28.0),
                margin: EdgeInsets.symmetric(horizontal: widget.spacing / 2),
                decoration: BoxDecoration(
                  color: widget.isPlaying
                      ? widget.activeColor
                      : widget.inactiveColor,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}
