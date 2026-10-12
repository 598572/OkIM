import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// WeChat-style composite group avatar.
/// Shows a custom image if [groupAvatarUrl] is set,
/// otherwise renders a grid of [memberAvatarUrls].
class GroupAvatar extends StatelessWidget {
  final String? groupAvatarUrl;
  final List<String> memberAvatarUrls;
  final double size;
  final double borderRadius;

  const GroupAvatar({
    super.key,
    this.groupAvatarUrl,
    this.memberAvatarUrls = const [],
    this.size = 48,
    this.borderRadius = 6,
    this.showGroupMark = false,
  });

  /// 右上角群标识（走查反馈：单聊/群聊区分不明显，成员数角标太弱——
  /// 改为头像右上角主色圆形「群」字小徽标，白描边，一眼区分）
  final bool showGroupMark;

  @override
  Widget build(BuildContext context) {
    Widget avatar;
    if (groupAvatarUrl != null && groupAvatarUrl!.isNotEmpty) {
      avatar = ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: CachedNetworkImage(
          imageUrl: groupAvatarUrl!,
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      );
    } else {
      avatar = _buildGridBody();
    }
    if (!showGroupMark) return avatar;
    // 右上角群标识小徽标（Stack + Positioned，clip none 允许溢出 2px）
    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        Positioned(
          right: -3,
          top: -3,
          child: Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: OkColors.primary,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 1.5),
            ),
            child: Text(
              '群',
              style: TextStyle(
                fontSize: size * 0.22,
                fontWeight: FontWeight.w600,
                color: Colors.white,
                height: 1.0,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGridBody() {
    final avatars = memberAvatarUrls.take(9).toList();
    // 成员头像异步加载：fallback ↔ 拼图用淡入淡出过渡，避免进群时突变闪烁
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: avatars.isEmpty
          ? KeyedSubtree(
              key: const ValueKey('group_avatar_fallback'),
              child: _buildFallback(),
            )
          : KeyedSubtree(
              key: const ValueKey('group_avatar_grid'),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(borderRadius),
                child: Container(
                  width: size,
                  height: size,
                  color: const Color(0xFFE8E8E8),
                  padding: EdgeInsets.all(size * 0.06),
                  child: _buildGrid(avatars),
                ),
              ),
            ),
    );
  }

  Widget _buildFallback() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.purple.withOpacity(0.1),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Icon(Icons.group, color: Colors.purple, size: size * 0.5),
    );
  }

  Widget _buildGrid(List<String> avatars) {
    final count = avatars.length;
    int cols;
    if (count <= 1) {
      cols = 1;
    } else if (count <= 4) {
      cols = 2;
    } else {
      cols = 3;
    }

    final gap = size * 0.04;
    final cellSize = (size - gap * (cols - 1) - size * 0.12) / cols;

    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: avatars.map((url) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(cellSize * 0.15),
          child: CachedNetworkImage(
            imageUrl: url,
            width: cellSize,
            height: cellSize,
            fit: BoxFit.cover,
            errorWidget: (_, __, ___) => Container(
              width: cellSize,
              height: cellSize,
              color: Colors.grey[300],
            ),
          ),
        );
      }).toList(),
    );
  }
}
