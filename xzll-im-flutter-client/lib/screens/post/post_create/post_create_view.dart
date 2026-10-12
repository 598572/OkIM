import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import 'post_create_controller.dart';

class PostCreateView extends GetView<PostCreateController> {
  const PostCreateView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('发帖'.tr),
        centerTitle: true,
        actions: [
          TextButton(
            onPressed: controller.isLoading.value ? null : controller.handlePublish,
            child: Obx(() => controller.isLoading.value
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Text('发布'.tr, style: const TextStyle(color: Colors.purple, fontSize: 16))),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: controller.contentController,
              decoration: InputDecoration(
                hintText: '分享你的想法...'.tr,
                border: InputBorder.none,
              ),
              maxLines: 6,
              maxLength: 500,
            ),
            const SizedBox(height: 12),
            // 谁可以看（三档选择，默认仅好友可见）
            Obx(() => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _onPickVisibility,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Text('谁可以看'.tr,
                            style: const TextStyle(
                                fontSize: 15, color: OkColors.textPrimary)),
                        const Spacer(),
                        Text(
                          PostVisibility.label(controller.visibility.value).tr,
                          style: const TextStyle(
                              fontSize: 14, color: OkColors.textSecondary),
                        ),
                        const Icon(Icons.chevron_right,
                            size: 20, color: OkColors.textTertiary),
                      ],
                    ),
                  ),
                )),
            const SizedBox(height: 8),
            // 已选图片（已上传 + 本地待上传）
            Obx(() => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // 已上传的图片（显示网络图片）
                ...controller.mediaUrls.asMap().entries.map((entry) => _buildImageItem(
                  index: entry.key,
                  child: Image.network(
                    entry.value,
                    width: 80, height: 80, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 80, height: 80, color: Colors.grey[200],
                      child: const Icon(Icons.broken_image, color: Colors.grey),
                    ),
                  ),
                )),
                // 本地待上传的图片（显示本地文件）
                ...controller.pendingImages.asMap().entries.map((entry) => _buildImageItem(
                  index: controller.mediaUrls.length + entry.key,
                  child: Image.file(
                    entry.value,
                    width: 80, height: 80, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 80, height: 80, color: Colors.grey[200],
                      child: const Icon(Icons.broken_image, color: Colors.grey),
                    ),
                  ),
                )),
                // 添加按钮（总数 < 9 时显示）
                if (controller.totalMediaCount < 9)
                  GestureDetector(
                    onTap: controller.pickImages,
                    child: Container(
                      width: 80, height: 80,
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey[300]!),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.add_photo_alternate, color: Colors.grey[400]),
                    ),
                  ),
              ],
            )),
            // 上传中提示
            Obx(() => controller.isUploading.value
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 8),
                        Text('正在上传图片...'.tr, style: const TextStyle(color: Colors.grey, fontSize: 13)),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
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

  /// 构建图片项（带删除按钮）
  Widget _buildImageItem({required int index, required Widget child}) {
    return Stack(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: child,
        ),
        Positioned(
          top: -4, right: -4,
          child: GestureDetector(
            onTap: () => controller.removeMedia(index),
            child: const CircleAvatar(
              radius: 10,
              backgroundColor: Colors.black54,
              child: Icon(Icons.close, size: 14, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}
