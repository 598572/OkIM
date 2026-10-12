import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_codes.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/emoji/emoji_data.dart';

/// 表情选择面板
///
/// 走查 8 轮：首个 tab 增加「大表情」分区（kStickers 12 项），点击直接
/// 发送 `[stk:emoji]` 大表情消息——打通「我的-表情」与聊天输入框。
///
/// CH7W-063 系统性视觉对齐微信基准：
/// - 分类 tab 从彩色 emoji 字符改为 Material 图标——彩色字符无法被选中态
///   统一染色，是「键盘有点丑」的主因；图标未选次级灰、选中随 TabBar 主色
/// - 选中标签从 primary 细线指示条改为微信式白底圆角块托住图标
///   （bgNav 上 surface 白块的微差托底）
/// - 网格 padding 收紧为上小下大、左右留边，格子满铺观感
/// - tab 栏容器包 SafeArea 吃掉底部系统手势区，外层面板给足
///   「网格 200 + tab 48 + 安全区」高度时 tab 栏正好紧贴屏幕底，
///   不再悬空出 bgNav 空条（此前「面板与输入栏间距很大」的来源之一）
class EmojiPickerWidget extends StatelessWidget {
  final Function(String emoji) onEmojiSelected;
  final Function() onBackspacePressed;

  /// 大表情点击（发送大表情消息）；为 null 时不展示大表情分区
  final Function(String emoji)? onStickerSelected;

  const EmojiPickerWidget({
    super.key,
    required this.onEmojiSelected,
    required this.onBackspacePressed,
    this.onStickerSelected,
  });

  /// CH7W-063：分类 → Material 图标映射（按分类名稳定映射；
  /// 彩色 emoji 字符仅保留在网格内容里，不再用于导航）。
  static IconData _categoryIcon(String name) {
    switch (name) {
      case '人物':
        return Icons.emoji_people;
      case '手势':
        return Icons.back_hand;
      case '爱心':
        return Icons.favorite_border;
      case '动物':
        return Icons.pets;
      case '食物':
        return Icons.restaurant;
      case '运动':
        return Icons.sports_soccer;
      case '建筑':
        return Icons.lightbulb_outline;
      case '出行':
        return Icons.directions_car;
      default:
        return Icons.tag_faces;
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasSticker = onStickerSelected != null;
    return DefaultTabController(
      length: EmojiData.categories.length + (hasSticker ? 1 : 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 200,
            child: TabBarView(
              children: [
                if (hasSticker)
                  GridView.builder(
                    // CH7W-063：上收下放、左右 12 满铺（旧 all(8) 四向均摊显稀疏）
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: 4,
                          crossAxisSpacing: 4,
                        ),
                    itemCount: kStickers.length,
                    itemBuilder: (context, index) {
                      final s = kStickers[index];
                      return GestureDetector(
                        onTap: () => onStickerSelected!(s.emoji),
                        child: Container(
                          alignment: Alignment.center,
                          child: Text(
                            s.emoji,
                            style: const TextStyle(fontSize: 40),
                          ),
                        ),
                      );
                    },
                  ),
                ...EmojiData.categories.map((category) {
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 8,
                          mainAxisSpacing: 4,
                          crossAxisSpacing: 4,
                        ),
                    itemCount: category.emojis.length,
                    itemBuilder: (context, index) {
                      final emoji = category.emojis[index];
                      return GestureDetector(
                        onTap: () => onEmojiSelected(emoji),
                        child: Container(
                          alignment: Alignment.center,
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 26),
                          ),
                        ),
                      );
                    },
                  );
                }),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              // CH7W-042：硬编码灰 → 语义背景/分割线令牌
              color: OkColors.bgNav,
              border: Border(
                top: BorderSide(color: OkColors.divider, width: 0.5),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: TabBar(
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        dividerHeight: 0,
                        // CH7W-024：紫色高亮 → 品牌主色（图标随 labelColor/unselectedLabelColor 自动染色）
                        labelColor: OkColors.primary,
                        unselectedLabelColor: OkColors.textSecondary,
                        // CH7W-063：微信式白底圆角选中标签，替代细线指示条
                        indicator: ShapeDecoration(
                          color: OkColors.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(OkRadius.r8),
                          ),
                        ),
                        indicatorSize: TabBarIndicatorSize.tab,
                        labelPadding:
                            const EdgeInsets.symmetric(horizontal: 6),
                        tabs: [
                          if (hasSticker)
                            const Tab(
                              height: 40,
                              child: Icon(Icons.mood, size: 24),
                            ),
                          ...EmojiData.categories.map((category) {
                            return Tab(
                              height: 40,
                              child: Icon(
                                  _categoryIcon(category.name),
                                  size: 24),
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: onBackspacePressed,
                    child: Container(
                      width: 48,
                      height: 48,
                      alignment: Alignment.center,
                      // CH7W-042：退格图标 → 次级文字令牌
                      child: Icon(
                        Icons.backspace_outlined,
                        color: OkColors.textSecondary,
                        size: 22,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
