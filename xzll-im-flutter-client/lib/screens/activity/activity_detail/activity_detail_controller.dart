import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/activity.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

class ActivityDetailController extends GetxController {
  final SocialService _service = SocialService();

  final Rx<Activity?> activity = Rx<Activity?>(null);
  final RxBool isLoading = false.obs;
  final RxBool isJoined = false.obs;

  String get activityId => Get.arguments as String? ?? '';

  @override
  void onInit() {
    super.onInit();
    loadDetail();
  }

  Future<void> loadDetail() async {
    isLoading(true);
    try {
      final result = await _service.getActivityDetail(activityId);
      if (result.success && result.data != null) {
        activity(Activity.fromJson(result.data!));
        isJoined(activity.value?.isJoined ?? false);
      }
    } finally {
      isLoading(false);
    }
  }

  Future<void> toggleJoin() async {
    final result = isJoined.value
        ? await _service.cancelActivity(activityId)
        : await _service.joinActivity(activityId);
    if (result.success) {
      isJoined(!isJoined.value);
      Get.snackbar('成功'.tr, isJoined.value ? '已参加活动'.tr : '已取消参加'.tr,
          backgroundColor: Colors.green, colorText: Colors.white);
      loadDetail(); // 刷新详情
    } else {
      Get.snackbar('提示'.tr, result.message ?? '操作失败'.tr,
          backgroundColor: Colors.orange, colorText: Colors.white);
    }
  }
}
