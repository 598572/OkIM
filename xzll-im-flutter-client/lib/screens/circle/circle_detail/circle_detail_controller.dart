import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/circle.dart';
import 'package:xzll_im_flutter_client/models/social/circle_member.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

class CircleDetailController extends GetxController with GetSingleTickerProviderStateMixin {
  final SocialService _service = SocialService();

  final Rx<Circle?> circle = Rx<Circle?>(null);
  final RxList<CircleMember> members = <CircleMember>[].obs;
  final RxList<Post> posts = <Post>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool isJoined = false.obs;
  final RxInt currentTab = 0.obs;
  final RxInt memberPage = 1.obs;
  final RxInt postPage = 1.obs;
  final RxBool hasMoreMembers = true.obs;
  final RxBool hasMorePosts = true.obs;

  late TabController tabController;

  String get circleId => Get.arguments as String? ?? '';

  @override
  void onInit() {
    super.onInit();
    tabController = TabController(length: 2, vsync: this);
    loadDetail();
  }

  @override
  void onClose() {
    tabController.dispose();
    super.onClose();
  }

  Future<void> loadDetail() async {
    isLoading(true);
    try {
      final result = await _service.getCircleDetail(circleId);
      if (result.success && result.data != null) {
        circle(Circle.fromJson(result.data!));
        isJoined(circle.value?.isJoined ?? false);
      }
      // 同时加载帖子和成员
      await Future.wait([loadPosts(), loadMembers()]);
    } finally {
      isLoading(false);
    }
  }

  Future<void> loadMembers() async {
    final result = await _service.getCircleMembers(circleId, page: memberPage.value);
    if (result.success && result.data != null) {
      final list = result.data!['records'] as List<dynamic>? ?? [];
      members.addAll(list.map((e) => CircleMember.fromJson(e)));
      if (list.isEmpty) hasMoreMembers(false);
      else memberPage(memberPage.value + 1);
    }
  }

  Future<void> loadPosts() async {
    final result = await _service.getCirclePosts(circleId, page: postPage.value);
    if (result.success && result.data != null) {
      final list = result.data!['records'] as List<dynamic>? ?? [];
      posts.addAll(list.map((e) => Post.fromJson(e)));
      if (list.isEmpty) hasMorePosts(false);
      else postPage(postPage.value + 1);
    }
  }

  Future<void> toggleJoin() async {
    final result = isJoined.value
        ? await _service.leaveCircle(circleId)
        : await _service.joinCircle(circleId);
    if (result.success) {
      isJoined(!isJoined.value);
      Get.snackbar('成功', isJoined.value ? '已加入圈子' : '已退出圈子',
          backgroundColor: Colors.green, colorText: Colors.white);
    } else {
      Get.snackbar('提示', result.message ?? '操作失败',
          backgroundColor: Colors.orange, colorText: Colors.white);
    }
  }
}
