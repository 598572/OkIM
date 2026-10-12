import 'package:flutter/material.dart';

/// OkIM 页面转场（照稿 .screen.sl-enter / .sl-exit）：
/// - 进场：右滑入 300ms cubic-bezier(.32,.72,0,1)
/// - 出场：右滑出 220ms cubic-bezier(.55,.06,.68,.19)，透明度降到 .85
///
/// GetX 用法（GetPage / Get.to）：
/// ```dart
/// GetPage(
///   name: '/xxx',
///   page: () => XxxPage(),
///   transitionDuration: okPushDuration,
///   transition: okPushTransition, // 需自定 route 时用 okPageRouteBuilder
/// )
/// ```
/// 自定义 GetPageRoute 时直接把 [okPushTransitionBuilder] 传给 customTranstion。
/// 进场时长（稿 screenIn 300ms）
const Duration okPushDuration = Duration(milliseconds: 300);

/// 出场时长（稿 screenOut 220ms）
const Duration okPopDuration = Duration(milliseconds: 220);

/// 进场曲线（稿 cubic-bezier(.32,.72,0,1)，easeOutCubic 变体）
const Cubic okPushCurve = Cubic(0.32, 0.72, 0, 1);

/// 出场曲线（稿 cubic-bezier(.55,.06,.68,.19)，easeInCubic 变体）
const Cubic okPopCurve = Cubic(0.55, 0.06, 0.68, 0.19);

/// 右进/右出转场 builder（SlideTransition 版，可直接接 GetPageRoute.customTranstion）
Widget okPushTransitionBuilder(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) {
  final curved = CurvedAnimation(
    parent: animation,
    curve: okPushCurve,
    reverseCurve: okPopCurve,
  );
  return SlideTransition(
    position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
        .animate(curved),
    // 稿 screenOut 出场降到 opacity .85：反向 1 → .85，正向 .85 → 1
    child: FadeTransition(
      opacity: Tween<double>(begin: 0.85, end: 1).animate(curved),
      child: child,
    ),
  );
}

/// 便捷：Material PageRouteBuilder 版（非 GetX 路由也可用）
PageRoute<T> okPageRouteBuilder<T>(WidgetBuilder builder, {RouteSettings? settings}) {
  return PageRouteBuilder<T>(
    pageBuilder: (context, animation, secondary) => builder(context),
    transitionDuration: okPushDuration,
    reverseTransitionDuration: okPopDuration,
    transitionsBuilder: (context, animation, secondary, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: okPushCurve,
        reverseCurve: okPopCurve,
      );
      return SlideTransition(
        position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
            .animate(curved),
        child: child,
      );
    },
    settings: settings,
  );
}
