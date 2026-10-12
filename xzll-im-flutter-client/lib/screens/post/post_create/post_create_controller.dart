import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_post_request.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

class PostCreateController extends GetxController {
  final SocialService _service = SocialService();

  final contentController = TextEditingController();
  final RxList<String> mediaUrls = <String>[].obs;
  // 本地待上传的图片文件列表
  final RxList<File> _pendingImages = <File>[].obs;
  final Rx<String?> circleId = Rx<String?>(null);
  final RxBool isLoading = false.obs;
  final RxBool isUploading = false.obs;
  final RxInt postType = 0.obs;

  /// 可见性：0=仅好友可见(默认)/1=公开/2=仅自己可见
  final RxInt visibility = 0.obs;

  @override
  void onInit() {
    super.onInit();
    circleId.value = Get.arguments as String?;
  }

  @override
  void onClose() {
    contentController.dispose();
    super.onClose();
  }

  /// 本地待上传图片列表（用于预览）
  List<File> get pendingImages => _pendingImages;

  /// 选择图片（支持多选，最多9张）
  Future<void> pickImages() async {
    final remaining = 9 - mediaUrls.length - _pendingImages.length;
    if (remaining <= 0) {
      Get.snackbar(
        '提示'.tr,
        '最多选择9张图片'.tr,
        backgroundColor: Colors.orange,
        colorText: Colors.white,
      );
      return;
    }

    final picker = ImagePicker();
    final images = await picker.pickMultiImage(imageQuality: 80);
    if (images.isEmpty) return;

    final toAdd = images.take(remaining);
    for (final image in toAdd) {
      _pendingImages.add(File(image.path));
    }
  }

  /// 删除已选图片（本地或已上传的）
  void removeMedia(int index) {
    if (index < mediaUrls.length) {
      mediaUrls.removeAt(index);
    } else {
      final localIndex = index - mediaUrls.length;
      if (localIndex >= 0 && localIndex < _pendingImages.length) {
        _pendingImages.removeAt(localIndex);
      }
    }
  }

  /// 获取总数（已上传 + 待上传）
  int get totalMediaCount => mediaUrls.length + _pendingImages.length;

  Future<void> handlePublish() async {
    if (contentController.text.trim().isEmpty && totalMediaCount == 0) {
      Get.snackbar(
        '提示'.tr,
        '请输入内容或添加图片'.tr,
        backgroundColor: Colors.orange,
        colorText: Colors.white,
      );
      return;
    }
    isLoading(true);
    try {
      // 先上传待上传的本地图片
      if (_pendingImages.isNotEmpty) {
        isUploading(true);
        for (final imageFile in _pendingImages) {
          final result = await _service.uploadFile(imageFile, type: 'image');
          if (result.success && result.data != null) {
            mediaUrls.add(result.data!);
          } else {
            Get.snackbar(
              '提示'.tr,
              '图片上传失败: @error'.trParams({'error': result.message ?? ''}),
              backgroundColor: Colors.orange,
              colorText: Colors.white,
            );
            isLoading(false);
            isUploading(false);
            return;
          }
        }
        _pendingImages.clear();
        isUploading(false);
      }

      final request = CreatePostRequest(
        content: contentController.text.trim(),
        circleId: circleId.value,
        postType: postType.value,
        mediaUrls: mediaUrls.isEmpty ? null : mediaUrls.toList(),
        visibility: visibility.value,
      );
      final result = await _service.publishPost(request);
      if (result.success) {
        Get.snackbar(
          '成功'.tr,
          '发布成功'.tr,
          backgroundColor: Colors.green,
          colorText: Colors.white,
        );
        Get.back(result: true);
      } else {
        Get.snackbar(
          '提示'.tr,
          result.message ?? '发布失败'.tr,
          backgroundColor: Colors.orange,
          colorText: Colors.white,
        );
      }
    } catch (e, s) {
      Get.snackbar(
        '错误'.tr,
        '网络异常'.tr,
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    } finally {
      isLoading(false);
      isUploading(false);
    }
  }
}
