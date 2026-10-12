import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// CH7W-065 头像尺寸分档（全库 16 档 → 8 档收敛）。
/// 就近归档映射：18→xs；26/27/28→s；32/36→m；40/44→l；48/52→xl；
/// 64/72/80→xxl；88/96/100→hero；120→full。调用处禁止裸写尺寸魔数。
abstract final class OkAvatarSize {
  static const double xs = 18; // 评论区头像组等贴片
  static const double s = 28; // 评论项/好友在看
  static const double m = 32; // 转发弹窗/成员选择器/签到格
  static const double l = 40; // 气泡/帖子作者/搜索行（内联场景）
  static const double xl = 48; // 列表行（通讯录/会话/群成员）
  static const double xxl = 64; // 我的页/空态/附近的人详情
  static const double hero = 96; // 资料大头像/通话主头像
  static const double full = 120; // 来电页全屏头像
}

/// 头像组件（设计系统 §1.1 头像彩底 + §1.4 头像约定）：
/// 全端统一方形圆角（--ds-r-8）（CH7W-053：作者拍板所有头像方形；
/// 通话页光晕圆环为装饰，头像本体仍方形）。
/// CH7W-065：唯一取色入口 avatarColorFor + 缓存图（CachedNetworkImage）。
class OkAvatar extends StatelessWidget {
  final String name;
  final String? imageUrl;
  final double size;
  final bool square;

  /// 自定义圆角（默认 r8；hero/full 大头像可传 r24 柔化直角感）
  final double? radius;

  const OkAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.size = 40,
    this.square = true,
    this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final fallback = _InitialAvatar(name: name, size: size, square: square, radius: radius);
    final url = imageUrl;
    if (url == null || url.isEmpty) return fallback;
    final r = BorderRadius.circular(radius ?? (square ? OkRadius.r8 : OkRadius.pill));
    return ClipRRect(
      borderRadius: r,
      child: CachedNetworkImage(
        imageUrl: url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorWidget: (_, _, _) => fallback,
      ),
    );
  }
}

class _InitialAvatar extends StatelessWidget {
  final String name;
  final double size;
  final bool square;
  final double? radius;

  const _InitialAvatar({
    required this.name,
    required this.size,
    required this.square,
    this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final initial = name.isEmpty ? '' : name.characters.first;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: avatarColorFor(name),
        borderRadius: BorderRadius.circular(radius ?? (square ? OkRadius.r8 : OkRadius.pill)),
      ),
      alignment: Alignment.center,
      // 空名兜底：中性人形图标（不再渲染「?」问号字符）
      child: initial.isEmpty
          ? Icon(Icons.person_outline,
              size: size * 0.55, color: OkColors.textInverse)
          : Text(
              initial,
              style: TextStyle(
                fontSize: size * 0.45,
                fontWeight: FontWeight.w600,
                color: OkColors.textInverse,
              ),
            ),
    );
  }
}

/// 按昵称稳定取色（设计系统 §1.1）：同一好友全局同色；空昵称取色板首色。
Color avatarColorFor(String name) {
  if (name.isEmpty) return OkColors.avatarColors.first;
  var hash = 0;
  for (final unit in name.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return OkColors.avatarColors[hash % OkColors.avatarColors.length];
}
