import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/activity.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

class ActivityListController extends GetxController {
  final SocialService _service = SocialService();

  final RxList<Activity> activities = <Activity>[].obs;
  final RxBool isLoading = false.obs;
  final RxInt currentPage = 1.obs;
  final RxBool hasMore = true.obs;
  // PP-074：currentType / activityTypes / selectType 随「假筛选」下线一并移除

  @override
  void onInit() {
    super.onInit();
    loadActivities();
  }

  Future<void> loadActivities() async {
    if (isLoading.value || !hasMore.value) return;
    isLoading(true);
    try {
      final result = await _service.getActivityList(page: currentPage.value);
      if (result.success && result.data != null) {
        final list = result.data!['records'] as List<dynamic>? ?? [];
        final newItems = list.map((e) => Activity.fromJson(e)).toList();
        if (newItems.isEmpty) {
          hasMore(false);
        } else {
          activities.addAll(newItems);
          currentPage(currentPage.value + 1);
        }
      }
    } catch (e, s) {
      Get.snackbar(
        '错误'.tr,
        '$e',
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    } finally {
      isLoading(false);
    }
  }

  Future<void> refresh() async {
    currentPage(1);
    hasMore(true);
    activities.clear();
    await loadActivities();
  }

  void goToDetail(String activityId) {
    Get.toNamed(RouterName.activityDetail, arguments: activityId);
  }

  void goToCreate() {
    Get.toNamed(RouterName.activityCreate);
  }
}
