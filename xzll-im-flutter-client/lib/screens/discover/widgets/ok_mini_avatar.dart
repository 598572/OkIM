import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/character_utils.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart' show avatarColorFor;

/// 迷你方形头像（看一看「N 位好友在看」头像组 / 群广场九宫格头像）。
///
/// 对齐设计稿 .t-av / .g-av .m：彩底 + 首字白字 + 小圆角。
class OkMiniAvatar extends StatelessWidget {
  const OkMiniAvatar({
    super.key,
    required this.name,
    this.size = 15,
    this.radius = 4,
    this.fontSize,
  });

  /// 名字（取首字渲染）
  final String name;

  final double size;
  final double radius;
  final double? fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: avatarColorFor(name),
        borderRadius: BorderRadius.circular(radius),
      ),
      alignment: Alignment.center,
      child: Text(
        firstChar(name),
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.9),
          fontSize: fontSize ?? size * 0.6,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
