import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/circle.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

class CircleListController extends GetxController {
  final SocialService _service = SocialService();

  final RxList<Circle> circles = <Circle>[].obs;
  final RxBool isLoading = false.obs;
  final RxString currentCategory = ''.obs;
  final RxInt currentPage = 1.obs;
  final RxBool hasMore = true.obs;

  /// 加载世代号（CH7W-054，与 PostListController 同构）：刷新/切分类时自增，
  /// 作废在途加载响应——否则「第 N 页在途 → 刷新重置页码 → 在途响应追加到
  /// 已清空的列表/页码错乱」→ 再次触底重复请求同一页 → 内容重复显示
  int _generation = 0;

  static const List<String> categories = ['全部', '兴趣', '养生', '生活', '文艺', '情感'];

  @override
  void onInit() {
    super.onInit();
    loadCircles();
  }

  void selectCategory(String category) {
    _generation++; // 作废在途响应（CH7W-054）
    currentCategory(category == '全部' ? '' : category);
    currentPage(1);
    hasMore(true);
    circles.clear();
    loadCircles();
  }

  Future<void> loadCircles() async {
    if (isLoading.value || !hasMore.value) return;
    isLoading(true);
    final gen = _generation;

    try {
      final result = await _service.getCircleList(
        category: currentCategory.value.isEmpty ? null : currentCategory.value,
        page: currentPage.value,
      );
      if (result.success && result.data != null) {
        // CH7W-054：期间发生过刷新/切分类 → 本响应已过期，丢弃
        if (gen != _generation) return;
        final list = result.data!['records'] as List<dynamic>? ?? [];
        final newCircles = list.map((e) => Circle.fromJson(e)).toList();
        if (newCircles.isEmpty) {
          hasMore(false);
        } else {
          // CH7W-058：防御性去重（与朋友圈同构）
          final existingIds = circles.map((c) => c.id).toSet();
          final fresh =
              newCircles.where((c) => !existingIds.contains(c.id)).toList();
          if (fresh.isNotEmpty) {
            circles.addAll(fresh);
          }
          currentPage(currentPage.value + 1);
        }
      } else {
        Get.snackbar(
          '提示',
          result.message ?? '加载失败',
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

  Future<void> refresh() async {
    _generation++; // 作废在途响应（CH7W-054）
    currentPage(1);
    hasMore(true);
    circles.clear();
    await loadCircles();
  }

  void goToDetail(String circleId) {
    Get.toNamed(RouterName.circleDetail, arguments: circleId);
  }

  void goToCreate() {
    Get.toNamed(RouterName.circleCreate);
  }
}
