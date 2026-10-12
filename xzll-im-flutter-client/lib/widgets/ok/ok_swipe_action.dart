import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 吸附目标计算（纯函数，照稿 initSwipe 松手逻辑，单测覆盖）：
/// [dx] 为本次拖拽相对位移（负=向左拖出操作钮）。
/// 滑过 -[threshold]（默认 44 = maxDrag/2）→ 吸附到 -[maxDrag]；不足弹回 0。
/// 返回值 clamp 在 [-maxDrag, 0]。
double swipeSnap(double dx, {double threshold = 44, double maxDrag = 88}) {
  if (maxDrag <= 0) return 0;
  final target = dx < -threshold ? -maxDrag : 0.0;
  return target.clamp(-maxDrag, 0.0);
}

/// 右滑操作手势组件（照稿 .swipe-item/.del + initSwipe）：
/// - 前景 child 跟手 translateX（clamp [-maxDrag, 0]，向左拖）
/// - 右侧操作按钮层（默认 88px 红底删除，可自定义 [actions]）
/// - 松手按 -44px 阈值吸附：滑过吸附展开、不足弹回（.2s cubic-bezier(.32,.72,0,1)）
/// - 点击操作钮自动收起并回调
class OkSwipeAction extends StatefulWidget {
  const OkSwipeAction({
    super.key,
    required this.child,
    this.actions,
    this.maxDrag = 88,
    this.threshold = 44,
  });

  final Widget child;

  /// 操作按钮（从左到右铺在 maxDrag 区内）；空则用默认红色「删除」
  final List<OkSwipeActionItem>? actions;

  final double maxDrag;
  final double threshold;

  @override
  State<OkSwipeAction> createState() => _OkSwipeActionState();
}

class OkSwipeActionItem {
  const OkSwipeActionItem({
    required this.label,
    required this.onTap,
    this.color = OkColors.danger,
  });

  final String label;
  final VoidCallback onTap;
  final Color color;
}

class _OkSwipeActionState extends State<OkSwipeAction> {
  double _dx = 0; // 当前吸附态偏移（0 或 -maxDrag）
  double _dragDx = 0; // 拖拽中的临时偏移
  bool _dragging = false;

  /// CH7W-038 全局互斥：当前展开的实例（static），新实例展开时收回旧的。
  /// State 持 widget 引用，dispose 必须清引用防泄漏。
  static _OkSwipeActionState? _expandedState;

  double get _current => _dragging ? _dragDx : _dx;

  /// 吸附展开：若已有展开实例先收回它，自己成为当前展开。
  void _claimExpanded() {
    final old = _expandedState;
    if (old != null && old != this && old.mounted) {
      old.setState(() => old._dx = 0);
    }
    _expandedState = this;
  }

  /// 收起并释放全局展开标记（仅当自己是当前展开时）。
  void _releaseExpanded() {
    if (_expandedState == this) _expandedState = null;
  }

  void _onDragStart(DragStartDetails d) {
    _dragging = true;
    _dragDx = _dx;
  }

  void _onDragUpdate(DragUpdateDetails d) {
    setState(() {
      _dragDx = (_dragDx + d.delta.dx).clamp(-widget.maxDrag, 0.0);
    });
  }

  void _onDragEnd(DragEndDetails d) {
    setState(() {
      // 照稿：松手按速度辅助判断——有向左余速也吸附展开
      final velocity = d.primaryVelocity ?? 0;
      final effective = velocity < -100 ? -widget.maxDrag : _dragDx;
      _dx = swipeSnap(effective, threshold: widget.threshold, maxDrag: widget.maxDrag);
      _dragging = false;
      _dragDx = 0;
    });
    if (_dx != 0) {
      _claimExpanded();
    } else {
      _releaseExpanded();
    }
  }

  @override
  void dispose() {
    _releaseExpanded();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.actions ??
        [OkSwipeActionItem(label: '删除'.tr, onTap: () {})];

    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      return Stack(
        children: [
          // 操作层（z-index 0，铺满高度）
          Positioned.fill(
            child: Row(
              children: [
                const Spacer(),
                ...actions.map((a) => Material(
                      color: a.color,
                      child: InkWell(
                        onTap: () {
                          setState(() => _dx = 0);
                          _releaseExpanded();
                          a.onTap();
                        },
                        child: SizedBox(
                          width: widget.maxDrag / actions.length,
                          child: Center(
                            child: Text(
                              a.label,
                              style: OkTextStyles.secondary.copyWith(
                                color: OkColors.textInverse,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ),
                      ),
                    )),
              ],
            ),
          ),
          // 前景层（z-index 1，跟手/吸附；Transform 包在 GestureDetector 外，
          // 保证 opaque 命中区随位移移动，展开后不遮住操作钮）
          AnimatedContainer(
            duration: _dragging
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: const Cubic(0.32, 0.72, 0, 1),
            transform: Matrix4.translationValues(_current, 0, 0),
            width: width,
            child: GestureDetector(
              onHorizontalDragStart: _onDragStart,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              behavior: HitTestBehavior.opaque,
              // 展开态点主体只收起不跳转（微信语义；review 实锤：展开态点主体
              // 直接导航 + ValueKey 保活返回仍展开，右 88px 删除钮区误触）。
              onTap: _current != 0
                  ? () {
                      setState(() => _dx = 0);
                      _releaseExpanded();
                    }
                  : null,
              child: AbsorbPointer(
                // 展开态吸收子树命中：child 内层 InkWell 不参与 arena，
                // 点击归外层「收起」处理；收起态正常透传
                absorbing: _current != 0,
                child: widget.child,
              ),
            ),
          ),
        ],
      );
    });
  }
}
