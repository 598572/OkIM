import 'dart:async';

import 'package:flutter/material.dart';

/// 长按包装组件（照稿 initSwipe 的 pointerdown 400ms 定时语义）：
/// 按下 [duration]（默认 400ms）未松手即触发 [onLongPressStart]；
/// 期间移动超过系统滑距或提前松手则取消。
/// 普通点击走 [onTap]（长按已触发后本次抬手不再触发 tap，照稿 lp 标记语义）。
class OkLongPress extends StatefulWidget {
  const OkLongPress({
    super.key,
    required this.child,
    required this.onLongPressStart,
    this.onTap,
    this.duration = const Duration(milliseconds: 400),
  });

  final Widget child;
  final VoidCallback onLongPressStart;
  final VoidCallback? onTap;

  /// 触发时长（照稿 400ms，可配）
  final Duration duration;

  @override
  State<OkLongPress> createState() => _OkLongPressState();
}

class _OkLongPressState extends State<OkLongPress> {
  Timer? _timer;
  bool _fired = false;
  Offset _startPos = Offset.zero;

  /// 位移取消阈值：慢速滑动（每帧未达系统滑距）累计超过该距离即取消长按，
  /// 防「想滑动却弹出长按菜单」（照稿 pointermove 判定语义）
  static const double _moveCancelDistance = 12;

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _cancelTimer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerMove: (e) {
        // 位移超阈值取消长按 timer（滑动意图）。
        // 抬手时：位移 <18px 系统滑距 → tap 手势存活，onTapUp 正常触发 onTap；
        // 位移 ≥18px → tap 输掉 arena 走 onTapCancel。长按已触发（_fired）后
        // 不再取消：菜单已弹出，防抬手误触发 onTap。
        if (!_fired &&
            _timer != null &&
            (e.position - _startPos).distance > _moveCancelDistance) {
          _cancelTimer();
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) {
          _startPos = d.globalPosition;
          _fired = false;
          _cancelTimer();
          _timer = Timer(widget.duration, () {
            _fired = true;
            widget.onLongPressStart();
          });
        },
        onTapUp: (_) {
          _cancelTimer();
          // 只判 _fired：位移 13-17px（<18 系统滑距，tap 手势仍存活）抬手
          // 仍应走 onTap（照稿 up() moved 但非 drag 仍 openChat）。
          // 位移 ≥18px 时 tap 输掉 arena 走 onTapCancel，不会到这里。
          if (!_fired) widget.onTap?.call();
          _fired = false;
        },
        onTapCancel: () {
          _cancelTimer();
          _fired = false;
        },
        child: widget.child,
      ),
    );
  }
}
