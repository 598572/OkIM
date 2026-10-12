import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_circle_request.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

class CircleCreateController extends GetxController {
  final SocialService _service = SocialService();

  final nameController = TextEditingController();
  final descriptionController = TextEditingController();
  final RxString selectedCategory = '兴趣'.obs;
  final RxBool isLoading = false.obs;

  static const List<String> categories = ['兴趣', '养生', '生活', '文艺', '情感', '其他'];

  @override
  void onClose() {
    nameController.dispose();
    descriptionController.dispose();
    super.onClose();
  }

  Future<void> handleCreate() async {
    if (nameController.text.trim().isEmpty) {
      Get.snackbar(
        '提示',
        '请输入圈子名称',
        backgroundColor: Colors.orange,
        colorText: Colors.white,
      );
      return;
    }
    isLoading(true);
    try {
      final request = CreateCircleRequest(
        name: nameController.text.trim(),
        description: descriptionController.text.trim().isEmpty
            ? null
            : descriptionController.text.trim(),
        category: selectedCategory.value,
      );
      final result = await _service.createCircle(request);
      if (result.success) {
        Get.snackbar(
          '成功',
          '圈子创建成功',
          backgroundColor: Colors.green,
          colorText: Colors.white,
        );
        Get.back(result: true);
      } else {
        Get.snackbar(
          '提示',
          result.message ?? '创建失败',
          backgroundColor: Colors.orange,
          colorText: Colors.white,
        );
      }
    } catch (e, s) {
      Get.snackbar(
        '错误',
        '网络异常',
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    } finally {
      isLoading(false);
    }
  }
}
