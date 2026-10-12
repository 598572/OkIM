import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/topic.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

class TopicDetailController extends GetxController {
  final SocialService _service = SocialService();

  final Rx<Topic?> topic = Rx<Topic?>(null);
  final RxList<Post> posts = <Post>[].obs;
  final RxBool isLoading = false.obs;
  final RxInt currentPage = 1.obs;
  final RxBool hasMore = true.obs;

  String get topicId => Get.arguments as String? ?? '';

  @override
  void onInit() {
    super.onInit();
    loadDetail();
  }

  Future<void> loadDetail() async {
    isLoading(true);
    try {
      final result = await _service.getTopicDetail(topicId);
      if (result.success && result.data != null) {
        // data可能包含topic信息和帖子列表
        if (result.data!['topic'] != null) {
          topic(Topic.fromJson(result.data!['topic']));
        }
        final list = result.data!['records'] as List<dynamic>? ?? [];
        posts.addAll(list.map((e) => Post.fromJson(e)));
      }
    } finally {
      isLoading(false);
    }
  }

  Future<void> loadMore() async {
    if (isLoading.value || !hasMore.value) return;
    isLoading(true);
    try {
      final result = await _service.getTopicDetail(topicId, page: currentPage.value);
      if (result.success && result.data != null) {
        final list = result.data!['records'] as List<dynamic>? ?? [];
        if (list.isEmpty) {
          hasMore(false);
        } else {
          posts.addAll(list.map((e) => Post.fromJson(e)));
          currentPage(currentPage.value + 1);
        }
      }
    } finally {
      isLoading(false);
    }
  }
}
