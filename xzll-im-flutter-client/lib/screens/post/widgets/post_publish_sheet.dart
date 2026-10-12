import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/post_publish_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';

/// 发布面板关闭后的结果判定（PP-086，纯函数便于钉测）。
///
/// [popped] 是面板自己 pop 的值（点了发布且面板还在 → true；用户放弃 → false；
/// 拖关/点遮罩 → null）；[pendingSubmitResult] 是关闭时仍在途的那次发布的结果。
///
/// **背景**：`showModalBottomSheet` 的 future 在面板关闭那一刻就完成且不带值，
/// 调用方见 `!= true` 就不刷新列表；而发布可能仍在途并稍后成功（面板已关，
/// 只能弹兜底 toast「已发布」）→ 用户看到「已发布」，列表里却没有新动态。
/// 拖关这条路**拦不住**：modal bottom sheet 的 `onClosing` 直调
/// `Navigator.pop(context)`（Flutter `bottom_sheet.dart` 的 `_ModalBottomSheet`），
/// 不是 `maybePop`，所以 `PopScope(canPop: false)` 对它无效。
bool? resolvePublishSheetResult(bool? popped, bool? pendingSubmitResult) {
  if (popped != null) return popped;
  return pendingSubmitResult == true ? true : null;
}

/// 朋友圈发布面板（微信级 §3.1）：文本输入 + 图片选择区（相册多选 ≤9 /
/// 拍照），九宫格缩略预览 + 角标删除，逐张上传 → publish。
///
/// [PostPublishSheet.show] 弹出；返回 true 表示发布成功（调用方刷新列表 + toast）。
class PostPublishSheet extends StatelessWidget {
  const PostPublishSheet({super.key, required this.controller});

  final PostPublishController controller;

  static Future<bool?> show(BuildContext context) async {
    final c = Get.put(PostPublishController());
    try {
      final popped = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: OkColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(OkRadius.r16)),
        ),
        builder: (_) => PostPublishSheet(controller: c),
      );
      // 拖关/点遮罩关闭不会带值 pop，但发布可能仍在途——等它出结果，
      // 否则「已发布」却看不到新动态（PP-086）。
      final pending = popped == null ? c.inFlightSubmit : null;
      final pendingResult = pending == null ? null : await pending;
      return resolvePublishSheetResult(popped, pendingResult);
    } finally {
      Get.delete<PostPublishController>();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 13, 0, 5),
              child: Text('发表朋友圈'.tr,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: OkColors.textTertiary)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: TextField(
                controller: controller.contentController,
                autofocus: true,
                maxLines: 4,
                maxLength: 500,
                style: const TextStyle(
                    fontSize: 15,
                    height: 1.5,
                    color: OkColors.textPrimary),
                decoration: InputDecoration(
                  hintText: '这一刻的想法…'.tr,
                  hintStyle: const TextStyle(color: OkColors.textTertiary),
                  isDense: true,
                  filled: true,
                  fillColor: OkColors.bgPage,
                  counterText: '',
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(OkRadius.r8)),
                    borderSide:
                        BorderSide(color: OkColors.dividerStrong, width: 0.5),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(OkRadius.r8)),
                    borderSide:
                        BorderSide(color: OkColors.dividerStrong, width: 0.5),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(OkRadius.r8)),
                    borderSide: BorderSide(color: OkColors.primary, width: 1),
                  ),
                ),
              ),
            ),
            // 谁可以看（微信级：行点击弹三档选择，默认仅好友可见）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _onPickVisibility,
                child: Row(
                  children: [
                    Text('谁可以看'.tr,
                        style: const TextStyle(
                            fontSize: 15, color: OkColors.textPrimary)),
                    const Spacer(),
                    Obx(() => Text(
                          PostVisibility.label(controller.visibility.value).tr,
                          style: const TextStyle(
                              fontSize: 14, color: OkColors.textSecondary),
                        )),
                    const Icon(Icons.chevron_right,
                        size: 20, color: OkColors.textTertiary),
                  ],
                ),
              ),
            ),
            // 图片九宫格：缩略 + 角标删除 + 添加格（相册/拍照）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Obx(() {
                if (controller.images.isEmpty && !controller.busy) {
                  return _AddTile(onTap: _onAddImage);
                }
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < controller.images.length; i++)
                      _ImageTile(
                        file: controller.images[i],
                        onDelete: () => controller.removeImage(i),
                      ),
                    if (controller.images.length < PostPublishController.maxImages)
                      _AddTile(onTap: _onAddImage),
                  ],
                );
              }),
            ),
            // 上传/发布进度 + 错误提示
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Obx(() {
                final parts = <Widget>[];
                if (controller.uploading.value) {
                  parts.add(const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: OkColors.primary),
                  ));
                  parts.add(const SizedBox(width: 8));
                  parts.add(Text(
                    '正在上传图片 @current/@total…'
                        .trParams({
                      'current': '${controller.uploadIndex.value}',
                      'total': '${controller.images.length}',
                    }),
                    style:
                        const TextStyle(fontSize: 12, color: OkColors.textTertiary),
                  ));
                } else if (controller.publishing.value) {
                  parts.add(const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: OkColors.primary),
                  ));
                  parts.add(const SizedBox(width: 8));
                  parts.add(Text('正在发布…'.tr,
                      style:
                          const TextStyle(fontSize: 12, color: OkColors.textTertiary)));
                }
                if (controller.error.value.isNotEmpty) {
                  parts.add(Text(
                    controller.error.value,
                    style: const TextStyle(fontSize: 12, color: OkColors.danger),
                  ));
                }
                return Row(children: parts);
              }),
            ),
            // 取消 / 发布
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Obx(() => _SheetBtn(
                          label: '取消'.tr,
                          primary: false,
                          // review P1-2：忙碌中禁用取消，防上传中关面板
                          onTap: controller.busy
                              ? null
                              : () => Navigator.of(context).pop(),
                        )),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Obx(() => _SheetBtn(
                          label: controller.busy ? '发布中…'.tr : '发布'.tr,
                          primary: true,
                          onTap:
                              controller.busy ? null : () => _onSubmit(context),
                        )),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 添加图片：拍照 / 从手机相册选择（照稿 OkSheet 两行项）
  Future<void> _onAddImage() async {
    await OkSheet.show(
      Get.context!,
      title: '添加图片'.tr,
      actions: [
        OkSheetAction(
          label: '拍照'.tr,
          icon: Icons.photo_camera_outlined,
          onTap: () => controller.pickImages(source: ImageSource.camera),
        ),
        OkSheetAction(
          label: '从手机相册选择'.tr,
          icon: Icons.photo_library_outlined,
          onTap: () => controller.pickImages(source: ImageSource.gallery),
        ),
      ],
    );
  }

  /// 谁可以看：三档选择（公开/仅好友可见/仅自己可见，默认仅好友可见）
  Future<void> _onPickVisibility() async {
    final current = controller.visibility.value;
    final index = await OkSheet.show(
      Get.context!,
      title: '谁可以看'.tr,
      actions: [
        OkSheetAction(
          label: PostVisibility.label(PostVisibility.public).tr,
          icon: current == PostVisibility.public ? Icons.check : null,
        ),
        OkSheetAction(
          label: PostVisibility.label(PostVisibility.friendsOnly).tr,
          icon: current == PostVisibility.friendsOnly ? Icons.check : null,
        ),
        OkSheetAction(
          label: PostVisibility.label(PostVisibility.private).tr,
          icon: current == PostVisibility.private ? Icons.check : null,
        ),
      ],
    );
    if (index == null) return;
    // 面板选项顺序 = 公开(1)/仅好友可见(0)/仅自己可见(2)
    controller.visibility.value = [
      PostVisibility.public,
      PostVisibility.friendsOnly,
      PostVisibility.private,
    ][index];
  }

  Future<void> _onSubmit(BuildContext context) async {
    final ok = await controller.submit();
    if (ok) {
      // review P1-2：上传期间面板可能已被 scrim 关闭（Get.context 指向顶层路由），
      // 必须用 sheet 自己的 context 判 mounted——面板已关时不弹顶层 pop
      if (context.mounted) {
        Navigator.of(context).pop(true);
      } else {
        OkToast.showToast('已发布'.tr);
      }
    } else if (controller.error.value.isNotEmpty) {
      OkToast.showToast(controller.error.value, err: true, showIcon: false);
    }
  }
}

/// 图片缩略格（84px 方 + 黑色半透明角标删除）
class _ImageTile extends StatelessWidget {
  const _ImageTile({required this.file, required this.onDelete});

  final File file;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 84,
      height: 84,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(OkRadius.r8),
            child: Image.file(
              file,
              width: 84,
              height: 84,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 84,
                height: 84,
                color: OkColors.bgChat,
                child: const Icon(Icons.broken_image,
                    size: 22, color: OkColors.textTertiary),
              ),
            ),
          ),
          Positioned(
            top: -6,
            right: -6,
            child: GestureDetector(
              onTap: onDelete,
              child: Container(
                width: 20,
                height: 20,
                decoration: const BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close,
                    size: 13, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 添加格（84px 虚边 + 相机 icon）
class _AddTile extends StatelessWidget {
  const _AddTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          color: OkColors.bgPage,
          borderRadius: BorderRadius.circular(OkRadius.r8),
          border: Border.all(color: OkColors.dividerStrong, width: 0.5),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.photo_camera_outlined,
                size: 24, color: OkColors.textTertiary),
            const SizedBox(height: 2),
            Text('添加'.tr,
                style: const TextStyle(fontSize: 11, color: OkColors.textTertiary)),
          ],
        ),
      ),
    );
  }
}

/// sheet 内 40px 文本按钮（与 OkSheet.showInput 同款）
class _SheetBtn extends StatelessWidget {
  const _SheetBtn({
    required this.label,
    required this.primary,
    required this.onTap,
  });

  final String label;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bg = primary ? OkColors.primary : OkColors.bgNav;
    final fg = primary ? OkColors.textInverse : OkColors.textPrimary;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        child: Container(
          height: 40,
          alignment: Alignment.center,
          child: Text(label,
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: fg)),
        ),
      ),
    );
  }
}
