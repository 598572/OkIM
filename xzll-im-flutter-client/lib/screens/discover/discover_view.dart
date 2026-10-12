import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'discover_logic.dart';

/// 发现页（照稿 docs/design/ch07-okim-prototype.html 发现页）：
/// 7 入口单一白色区块，彩色图标块（入口色 14% 透明底 + 原色 icon）+
/// 名称 + chevron，整宽 hairline 分割，按下态 --ds-bg-press。
class DiscoverView extends GetView<DiscoverLogic> {
  const DiscoverView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('发现'.tr, style: OkTextStyles.title),
        centerTitle: true,
      ),
      body: Container(
        color: OkColors.surface,
        child: ListView.builder(
          itemCount: controller.menuItems.length,
          itemBuilder: (context, index) {
            final item = controller.menuItems[index];
            final isLast = index == controller.menuItems.length - 1;
            return Column(
              children: [
                InkWell(
                  onTap: () => controller.onItemTap(item),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: OkSpacing.s16,
                      vertical: OkSpacing.s12,
                    ),
                    child: Row(
                      children: [
                        // 彩色图标块：入口色 14% 透明底（原型 color-mix 14%）+ 原色 icon
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: item.color.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Icon(item.icon, color: item.color, size: 18),
                        ),
                        const SizedBox(width: OkSpacing.s12),
                        Expanded(
                          child: Text(
                            item.title.tr,
                            style: const TextStyle(
                              fontSize: 16,
                              color: OkColors.textPrimary,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right,
                          color: OkColors.textTertiary,
                          size: 16,
                        ),
                      ],
                    ),
                  ),
                ),
                if (!isLast)
                  const Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: OkColors.divider,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
