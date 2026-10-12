import 'dart:async';

import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 全局轻反馈（照稿 .ok-toast / .ok-snack）。
///
/// - [OkToast]：底部上移黑底 78% 圆角卡（r12、padding 20/28、14px 白字），
///   可带 44px 圆形图标（成功绿底对勾 / 失败红底叉），2s 自动消失。
/// - [OkSnackbar]：白底底部卡（r10 + 阴影）+ 绿色 action 按钮，3.5s——删除类撤销标配。
abstract final class OkToast {
  /// 展示 toast。
  ///
  /// [err] 为 true 时红底叉图标，否则绿底对勾；[showIcon] 为 false 时纯文字。
  /// 同一时间只保留一个（新的顶掉旧的，照稿 toastTimer 复用语义）。
  static void showToast(
    String msg, {
    bool err = false,
    bool showIcon = true,
    Duration duration = const Duration(milliseconds: 2000),
  }) {
    final context = _rootContext();
    if (context == null) return;
    _ToastRoute.popCurrent(context);
    Navigator.of(context, rootNavigator: true).push(_ToastRoute(
      duration: duration,
      child: _ToastCard(msg: msg, err: err, showIcon: showIcon),
      alignment: Alignment.bottomCenter,
      margin: const EdgeInsets.only(bottom: 130),
    ));
  }

  static BuildContext? _rootContext() => _findNavigatorContext();
}


/// 从根向下找第一个 Navigator 的 context（rootElement 在 Navigator 之上，不能直接用）
BuildContext? _findNavigatorContext() {
  BuildContext? found;
  void visit(Element el) {
    if (found != null) return;
    if (el.widget is Navigator) {
      found = el;
      return;
    }
    el.visitChildElements(visit);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) visit(root);
  return found;
}

/// 撤销类 snackbar（照稿 snackbar()：底部白卡 + 绿色 action，3.5s 自动关）。
abstract final class OkSnackbar {
  static void show(
    String msg,
    String actionLabel,
    VoidCallback onAction, {
    Duration duration = const Duration(milliseconds: 3500),
  }) {
    final ctx = _findNavigatorContext();
    if (ctx == null) return;
    _ToastRoute.popCurrent(ctx);
    Navigator.of(ctx, rootNavigator: true).push(_ToastRoute(
      duration: duration,
      alignment: Alignment.bottomCenter,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 36),
      child: Material(
        color: OkColors.surface,
        borderRadius: BorderRadius.circular(OkRadius.r8 + 2),
        elevation: 6,
        shadowColor: const Color(0x29000000),
        child: InkWell(
          borderRadius: BorderRadius.circular(OkRadius.r8 + 2),
          onTap: () {
            Navigator.of(ctx, rootNavigator: true).pop();
            onAction();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: 13),
            child: Row(
              children: [
                Expanded(
                  child: Text(msg,
                      style: OkTextStyles.secondary
                          .copyWith(color: OkColors.textPrimary)),
                ),
                Text(
                  actionLabel,
                  style: OkTextStyles.secondary.copyWith(
                    color: OkColors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
  }
}

/// toast 卡片（照稿 .ok-toast：黑底 78%、r12、竖排图标+文字、minWidth 130）
class _ToastCard extends StatelessWidget {
  const _ToastCard({required this.msg, required this.err, required this.showIcon});

  final String msg;
  final bool err;
  final bool showIcon;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 130),
      padding: const EdgeInsets.symmetric(
        horizontal: 28, vertical: OkSpacing.s24 - 4),
      decoration: BoxDecoration(
        color: OkColors.toastBg,
        borderRadius: BorderRadius.circular(OkRadius.r12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (showIcon) ...[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: err ? OkColors.danger : OkColors.success,
                shape: BoxShape.circle,
              ),
              child: Icon(
                err ? Icons.close : Icons.check,
                size: 24,
                color: OkColors.textInverse,
              ),
            ),
            const SizedBox(height: OkSpacing.s12 - 2),
          ],
          Text(msg,
              style: OkTextStyles.secondary.copyWith(
                color: OkColors.textInverse,
                fontSize: 14,
              )),
        ],
      ),
    );
  }
}

/// 底部轻提示路由：透明遮罩不可点、进入时底部上移淡入、[duration] 后自动 pop。
class _ToastRoute extends PopupRoute<void> {
  _ToastRoute({
    required this.child,
    required this.alignment,
    required this.margin,
    this.duration = const Duration(milliseconds: 2000),
  });

  final Widget child;
  final Alignment alignment;
  final EdgeInsets margin;
  final Duration duration;

  Timer? _timer;
  static _ToastRoute? _current;

  /// 顶掉前一个还在展示的轻提示（照稿 toastTimer clearTimeout 语义）
  static void popCurrent(BuildContext context) {
    final cur = _current;
    if (cur != null && cur.isActive) {
      cur._timer?.cancel();
      Navigator.of(context, rootNavigator: true).removeRoute(cur);
    }
  }

  @override
  void install() {
    super.install();
    _current = this;
  }

  @override
  TickerFuture didPush() {
    final future = super.didPush();
    _timer = Timer(duration, () {
      if (isActive && !navigator!.userGestureInProgress) {
        navigator?.removeRoute(this);
      }
    });
    return future;
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (identical(_current, this)) _current = null;
    super.dispose();
  }

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    return Align(
      alignment: alignment,
      child: Padding(padding: margin, child: child),
    );
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: const Cubic(0.32, 0.72, 0, 1),
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.12),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
