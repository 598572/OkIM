import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_activity_request.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

class ActivityCreateController extends GetxController {
  final SocialService _service = SocialService();

  final titleController = TextEditingController();
  final descriptionController = TextEditingController();
  final locationController = TextEditingController();
  final maxMembersController = TextEditingController();
  final Rx<DateTime?> activityTime = Rx<DateTime?>(null);
  final RxInt activityType = 1.obs;
  final RxBool isLoading = false.obs;

  static const List<Map<String, dynamic>> activityTypes = [
    {'label': '广场舞', 'value': 1},
    {'label': '太极', 'value': 2},
    {'label': '钓鱼', 'value': 3},
    {'label': '聚餐', 'value': 4},
    {'label': '旅游', 'value': 5},
    {'label': '其他', 'value': 6},
  ];

  @override
  void onClose() {
    titleController.dispose();
    descriptionController.dispose();
    locationController.dispose();
    maxMembersController.dispose();
    super.onClose();
  }

  void setActivityTime(DateTime time) {
    activityTime(time);
  }

  Future<void> handleCreate() async {
    if (titleController.text.trim().isEmpty) {
      Get.snackbar(
        '提示'.tr,
        '请输入活动标题'.tr,
        backgroundColor: Colors.orange,
        colorText: Colors.white,
      );
      return;
    }
    if (activityTime.value == null) {
      Get.snackbar(
        '提示'.tr,
        '请选择活动时间'.tr,
        backgroundColor: Colors.orange,
        colorText: Colors.white,
      );
      return;
    }

    isLoading(true);
    try {
      final request = CreateActivityRequest(
        title: titleController.text.trim(),
        description: descriptionController.text.trim().isEmpty
            ? null
            : descriptionController.text.trim(),
        activityType: activityType.value,
        location: locationController.text.trim().isEmpty
            ? null
            : locationController.text.trim(),
        activityTime: activityTime.value!.toIso8601String(),
        maxMembers: maxMembersController.text.trim().isEmpty
            ? null
            : int.tryParse(maxMembersController.text.trim()),
      );
      final result = await _service.createActivity(request);
      if (result.success) {
        Get.snackbar(
          '成功'.tr,
          '活动创建成功'.tr,
          backgroundColor: Colors.green,
          colorText: Colors.white,
        );
        Get.back(result: true);
      } else {
        Get.snackbar(
          '提示'.tr,
          result.message ?? '创建失败'.tr,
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
    }
  }
}
