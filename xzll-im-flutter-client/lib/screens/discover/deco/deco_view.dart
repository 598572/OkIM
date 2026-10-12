import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/ok_discover_toast.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/theme/theme_controller.dart';

/// 装扮中心（D5）：气泡皮肤 4 款 + 聊天背景 4 款选择卡片，
/// 点选调 ThemeController.setSkin/setBg 即时生效（Rx + SharedPreferences 持久化）。
/// 样式对齐设计稿 renderDeco（DECO_SKINS / DECO_BGS）。
class DecoView extends StatelessWidget {
  const DecoView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Get.find<ThemeController>();
    return Scaffold(
      appBar: AppBar(title: Text('装扮'.tr), centerTitle: true),
      body: Obx(() {
        final skin = theme.skin.value;
        final bg = theme.bg.value;
        return ListView(
          children: [
            _SectionTitle('聊天气泡皮肤'.tr),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Row(
                children: [
                  for (final s in BubbleSkin.values) ...[
                    if (s != BubbleSkin.values.first) const SizedBox(width: 12),
                    Expanded(
                      child: _DecoCard(
                        applied: skin == s,
                        label: _skinLabel(s),
                        previewColor: theme.chatBackgroundColor,
                        bubbleColor: s.bubbleColor,
                        bubbleTextColor: s.textColor,
                        bubbleText: '今天也要元气满满'.tr,
                        onTap: () {
                          theme.setSkin(s);
                          okDiscoverToast(context, '已切换气泡皮肤'.tr);
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
            _SectionTitle('聊天背景'.tr),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Row(
                children: [
                  for (final b in ChatBg.values) ...[
                    if (b != ChatBg.values.first) const SizedBox(width: 12),
                    Expanded(
                      child: _DecoCard.bg(
                        applied: bg == b,
                        label: _bgLabel(b),
                        previewColor: b.color,
                        onTap: () {
                          theme.setBg(b);
                          okDiscoverToast(context, '已切换聊天背景'.tr);
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                '装扮对全部会话生效 · 已保存到本地'.tr,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: OkColors.textTertiary),
              ),
            ),
            const SizedBox(height: 14),
          ],
        );
      }),
    );
  }

  String _skinLabel(BubbleSkin skin) {
    // 按枚举派发（非按文案派发），展示文案走 .tr
    switch (skin) {
      case BubbleSkin.green:
        return '默认青绿'.tr;
      case BubbleSkin.blue:
        return '海盐蓝'.tr;
      case BubbleSkin.purple:
        return '气泡紫'.tr;
      case BubbleSkin.dark:
        return '深空黑'.tr;
    }
  }

  String _bgLabel(ChatBg bg) {
    switch (bg) {
      case ChatBg.def:
        return '默认米灰'.tr;
      case ChatBg.mint:
        return '薄荷'.tr;
      case ChatBg.sand:
        return '暖沙'.tr;
      case ChatBg.mist:
        return '雾蓝'.tr;
    }
  }
}

/// 分组标题：对齐设计稿 .deco-sec
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Text(text, style: const TextStyle(fontSize: 13, color: OkColors.textSecondary)),
    );
  }
}

/// 选择卡片：对齐设计稿 .deco-card（预览区 + 底部说明 + 右上角「使用中/使用」徽标）
class _DecoCard extends StatelessWidget {
  // 原 const 构造：previewText 初值要走 .tr，去 const
  _DecoCard({
    required this.applied,
    required this.label,
    required this.previewColor,
    required this.bubbleColor,
    required this.bubbleTextColor,
    required this.bubbleText,
    required this.onTap,
  })  : isBg = false,
        previewText = null;

  _DecoCard.bg({
    required this.applied,
    required this.label,
    required this.previewColor,
    required this.onTap,
  })  : isBg = true,
        bubbleColor = OkColors.surface,
        bubbleTextColor = OkColors.textPrimary,
        bubbleText = null,
        previewText = '聊天背景'.tr;

  final bool applied;
  final String label;

  /// 预览区底色：皮肤卡 = 当前聊天背景；背景卡 = 该背景色本身
  final Color previewColor;

  /// 气泡底色/文字色（皮肤卡用；背景卡固定白底深字）
  final Color bubbleColor;
  final Color bubbleTextColor;

  /// 气泡文案（皮肤卡 =「今天也要元气满满」；背景卡 =「聊天背景」）
  final String? bubbleText;
  final String? previewText;

  final bool isBg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: OkColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            width: 0.5,
            color: applied ? OkColors.primary : OkColors.divider,
          ),
          boxShadow: applied
              ? [BoxShadow(color: OkColors.primary.withValues(alpha: 0.35), spreadRadius: 1)]
              : null,
        ),
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 预览区（高 86）
                Container(
                  height: 86,
                  width: double.infinity,
                  color: previewColor,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 74),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                    decoration: BoxDecoration(
                      color: bubbleColor,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(10),
                        topRight: Radius.circular(10),
                        bottomLeft: Radius.circular(10),
                        bottomRight: Radius.circular(3),
                      ),
                    ),
                    child: Text(
                      bubbleText ?? previewText!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, height: 1.35, color: bubbleTextColor),
                    ),
                  ),
                ),
                // 底部说明
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: OkColors.divider, width: 0.5)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: OkColors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        applied ? '已应用'.tr : '点击应用'.tr,
                        style: const TextStyle(fontSize: 11, color: OkColors.textTertiary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            // 右上角徽标
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: applied ? OkColors.primary : OkColors.textTertiary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  applied ? '✓ 使用中'.tr : '使用'.tr,
                  style: const TextStyle(fontSize: 10, color: OkColors.textInverse),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
