import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/social/topic.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// 话题列表拉取签名（供单测注入桩，绕开网络 IO）
typedef TopicListFetcher = Future<ApiResponse<Map<String, dynamic>>> Function();

/// 话题广场控制器（微信级：删 mock 种子，接真接口 topic/list，无本地点赞/评论）。
class TopicListController extends GetxController {
  TopicListController({TopicListFetcher? fetcher})
      : _fetch = fetcher ?? _defaultFetch;

  final TopicListFetcher _fetch;

  static Future<ApiResponse<Map<String, dynamic>>> _defaultFetch() =>
      SocialService().getTopicList();

  /// 话题列表（服务端返回即替换；加载中/失败由 isLoading/loadFailed 驱动页面四态）
  final RxList<Topic> topics = <Topic>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool loadFailed = false.obs;

  @override
  void onInit() {
    super.onInit();
    load();
  }

  /// 加载话题列表；失败且无数据时置 loadFailed（驱动失败态 + 重试）
  Future<void> load() async {
    isLoading(true);
    loadFailed(false);
    try {
      final result = await _fetch();
      final records = result.data?['records'];
      if (result.success && records is List) {
        topics.value =
            records.map((e) => Topic.fromJson(e as Map<String, dynamic>)).toList();
      } else if (topics.isEmpty) {
        loadFailed(true);
      }
    } catch (_) {
      if (topics.isEmpty) loadFailed(true);
    } finally {
      isLoading(false);
    }
  }

  /// 进话题详情（真接口 topic/detail 帖子流）
  void goToDetail(Topic topic) {
    Get.toNamed(RouterName.topicDetail, arguments: topic.id);
  }
}
