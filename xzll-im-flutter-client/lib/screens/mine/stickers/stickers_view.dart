import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_codes.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_scope.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// 表情商店（照稿 s-stickers / renderStk）：
/// 4 列 12 格大 emoji，点击直接把 `[stk:emoji]` 发到当前会话；
/// 无当前会话 toast 拦截；发送过的格子标记「· 已发送」（PP-076：原「已常驻」为假承诺）。
class StickersView extends StatefulWidget {
  const StickersView({super.key});

  @override
  State<StickersView> createState() => _StickersViewState();
}

class _StickersViewState extends State<StickersView> {
  final Set<int> _added = <int>{};

  Future<void> _onTap(int index) async {
    if (!StickerScope.hasChat) {
      OkToast.showToast('先打开一个会话，再来发送表情'.tr, showIcon: false);
      return;
    }
    final s = kStickers[index];
    final ok = await StickerScope.sendToCurrent(buildStickerMessage(s.emoji));
    if (!mounted) return; // 慢网络发送期间页面可能已退出
    if (!ok) {
      OkToast.showToast('发送失败，请稍后再试'.tr, err: true);
      return;
    }
    setState(() => _added.add(index));
    Get.back();
    OkToast.showToast('已发送「@name」'.trParams({'name': s.name.tr}));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('表情'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                OkSpacing.s16, OkSpacing.s12, OkSpacing.s16, OkSpacing.s4),
            child: Text('点击表情，直接发送到当前聊天'.tr,
                style: OkTextStyles.secondary),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(OkSpacing.s12),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: OkSpacing.s8,
                crossAxisSpacing: OkSpacing.s8,
                childAspectRatio: 0.92,
              ),
              itemCount: kStickers.length,
              itemBuilder: (context, i) {
                final s = kStickers[i];
                final added = _added.contains(i);
                return InkWell(
                  onTap: () => _onTap(i),
                  borderRadius: BorderRadius.circular(OkRadius.r8),
                  child: Container(
                    decoration: BoxDecoration(
                      color: OkColors.surface,
                      borderRadius: BorderRadius.circular(OkRadius.r8),
                    ),
                    padding: const EdgeInsets.all(OkSpacing.s8),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(s.emoji,
                            style: const TextStyle(fontSize: 34)),
                        const SizedBox(height: OkSpacing.s4),
                        Text(
                          // PP-076：原为「· 已常驻」——但该标记只存在于本页 State、
                          // 发送后立即 Get.back() 退出，且聊天表情面板恒显示全部 12 项、
                          // 不区分是否发过：「常驻」是没有任何实现支撑的假承诺。
                          // 改为如实描述刚刚发生的事（已发送）。
                          added
                              ? '@name · 已发送'.trParams({'name': s.name.tr})
                              : s.name.tr,
                          style: OkTextStyles.micro.copyWith(
                              fontSize: 11, color: OkColors.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
