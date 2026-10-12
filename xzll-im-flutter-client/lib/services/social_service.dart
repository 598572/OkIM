import 'dart:io';
import 'package:dio/dio.dart';
import 'package:get/get.dart' hide FormData, MultipartFile;
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/social/nearby_user.dart';
import 'package:xzll_im_flutter_client/models/social/post_like.dart';
import 'package:xzll_im_flutter_client/models/social/topic.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_circle_request.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_post_request.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_comment_request.dart';
import 'package:xzll_im_flutter_client/models/request/social/send_greeting_request.dart';
import 'package:xzll_im_flutter_client/models/request/social/handle_greeting_request.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_activity_request.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';

class SocialService {
  static final SocialService _instance = SocialService._internal();
  factory SocialService() => _instance;
  SocialService._internal();

  // ========== Circle ==========
  Future<ApiResponse<Map<String, dynamic>>> getCircleList({
    String? category,
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.circleList,
        queryParameters: {
          if (category != null) 'category': category,
          'page': page,
          'size': size,
        },
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取圈子列表失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getCircleDetail(String id) async {
    try {
      final resp = await DioClient.get('${ApiConstants.circleDetail}/$id');
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取圈子详情失败'.tr);
    }
  }

  Future<ApiResponse<dynamic>> createCircle(CreateCircleRequest request) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.circleCreate,
        data: request.toJson(),
      );
      return _parseResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('创建圈子失败'.tr);
    }
  }

  Future<ApiResponse<bool>> joinCircle(String id) async {
    try {
      final resp = await DioClient.post('${ApiConstants.circleJoin}/$id');
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? true);
      }
      return ApiResponse.error(parsed.msg ?? '加入圈子失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('加入圈子失败'.tr);
    }
  }

  Future<ApiResponse<bool>> leaveCircle(String id) async {
    try {
      final resp = await DioClient.post('${ApiConstants.circleLeave}/$id');
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? true);
      }
      return ApiResponse.error(parsed.msg ?? '退出圈子失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('退出圈子失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getCircleMembers(
    String id, {
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        '${ApiConstants.circleMembers}/$id',
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取圈子成员失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getCirclePosts(
    String id, {
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        '${ApiConstants.circlePosts}/$id',
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取圈子帖子失败'.tr);
    }
  }

  // ========== Post ==========
  Future<ApiResponse<Map<String, dynamic>>> getPostList({
    String? circleId,
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.postList,
        queryParameters: {
          if (circleId != null) 'circleId': circleId,
          'page': page,
          'size': size,
        },
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取帖子列表失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getPostDetail(String id) async {
    try {
      final resp = await DioClient.get('${ApiConstants.postDetail}/$id');
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取帖子详情失败'.tr);
    }
  }

  Future<ApiResponse<dynamic>> publishPost(CreatePostRequest request) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.postPublish,
        data: request.toJson(),
      );
      return _parseResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('发布帖子失败'.tr);
    }
  }

  Future<ApiResponse<bool>> likePost(String id) async {
    try {
      final resp = await DioClient.post('${ApiConstants.postLike}/$id');
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? true);
      }
      return ApiResponse.error(parsed.msg ?? '操作失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('点赞失败'.tr);
    }
  }

  Future<ApiResponse<dynamic>> commentPost(CreateCommentRequest request) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.postComment,
        data: request.toJson(),
      );
      return _parseResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('评论失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getComments(
    String postId, {
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        '${ApiConstants.postComments}/$postId',
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取评论失败'.tr);
    }
  }

  Future<ApiResponse<bool>> deletePost(String id) async {
    try {
      final resp = await DioClient.delete('${ApiConstants.postDelete}/$id');
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? true);
      }
      return ApiResponse.error(parsed.msg ?? '删除失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('删除帖子失败'.tr);
    }
  }

  /// 点赞用户列表（详情页点赞墙：头像叠列 +「等 N 人觉得很赞」）
  Future<ApiResponse<List<PostLike>>> getPostLikes(String postId) async {
    try {
      final resp = await DioClient.get('${ApiConstants.postLikes}/$postId');
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        final list = parsed.data is List
            ? parsed.data as List<dynamic>
            : <dynamic>[];
        return ApiResponse.success(
          list.map((e) => PostLike.fromJson(e)).toList(),
        );
      }
      return ApiResponse.error(parsed.msg ?? '获取点赞列表失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('获取点赞列表失败'.tr);
    }
  }

  // ========== Discovery ==========

  /// 上报当前位置（激活 Redis GEO，供「附近的人」发现）
  Future<ApiResponse<bool>> reportLocation(double lng, double lat) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.reportLocation,
        data: {'lng': lng, 'lat': lat},
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data == true);
      }
      return ApiResponse.error(parsed.msg ?? '位置上报失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('位置上报失败'.tr);
    }
  }

  Future<ApiResponse<List<NearbyUser>>> getNearbyUsers({
    double? longitude,
    double? latitude,
    double distance = 10,
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.nearbyUsers,
        queryParameters: {
          if (longitude != null) 'longitude': longitude,
          if (latitude != null) 'latitude': latitude,
          'distance': distance,
          'page': page,
          'size': size,
        },
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        final list = parsed.data is List ? parsed.data as List<dynamic> : <dynamic>[];
        return ApiResponse.success(
          list.map((e) => NearbyUser.fromJson(e)).toList(),
        );
      }
      return ApiResponse.error(parsed.msg ?? '获取附近用户失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('获取附近用户失败'.tr);
    }
  }

  Future<ApiResponse<List<NearbyUser>>> getRecommendUsers({
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.recommendUsers,
        queryParameters: {'page': page, 'size': size},
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        final list = parsed.data is List ? parsed.data as List<dynamic> : <dynamic>[];
        return ApiResponse.success(
          list.map((e) => NearbyUser.fromJson(e)).toList(),
        );
      }
      return ApiResponse.error(parsed.msg ?? '获取推荐用户失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('获取推荐用户失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getHotPosts({
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.hotPosts,
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取热门帖子失败'.tr);
    }
  }

  // ========== Greeting ==========
  Future<ApiResponse<dynamic>> sendGreeting(SendGreetingRequest request) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.greetingSend,
        data: request.toJson(),
      );
      return _parseResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('发送招呼失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getReceivedGreetings({
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.greetingReceived,
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取招呼列表失败'.tr);
    }
  }

  Future<ApiResponse<bool>> handleGreeting(
    HandleGreetingRequest request,
  ) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.greetingHandle(request.greetingId),
        data: request.toJson(),
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? true);
      }
      return ApiResponse.error(parsed.msg ?? '操作失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('处理招呼失败'.tr);
    }
  }

  // ========== Topic ==========
  Future<ApiResponse<Map<String, dynamic>>> getTopicList({
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.topicList,
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取话题列表失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getTopicDetail(
    String id, {
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        '${ApiConstants.topicDetail}/$id',
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取话题详情失败'.tr);
    }
  }

  Future<ApiResponse<List<Topic>>> getHotTopics({int limit = 10}) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.topicHot,
        queryParameters: {'limit': limit},
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        final list = parsed.data is List ? parsed.data as List<dynamic> : <dynamic>[];
        return ApiResponse.success(list.map((e) => Topic.fromJson(e)).toList());
      }
      return ApiResponse.error(parsed.msg ?? '获取热门话题失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('获取热门话题失败'.tr);
    }
  }

  // ========== Activity ==========
  Future<ApiResponse<Map<String, dynamic>>> getActivityList({
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.activityList,
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取活动列表失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getActivityDetail(String id) async {
    try {
      final resp = await DioClient.get('${ApiConstants.activityDetail}/$id');
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取活动详情失败'.tr);
    }
  }

  Future<ApiResponse<dynamic>> createActivity(
    CreateActivityRequest request,
  ) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.activityCreate,
        data: request.toJson(),
      );
      return _parseResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('创建活动失败'.tr);
    }
  }

  Future<ApiResponse<bool>> joinActivity(String id) async {
    try {
      final resp = await DioClient.post('${ApiConstants.activityJoin}/$id');
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? true);
      }
      return ApiResponse.error(parsed.msg ?? '参加活动失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('参加活动失败'.tr);
    }
  }

  Future<ApiResponse<bool>> cancelActivity(String id) async {
    try {
      final resp = await DioClient.post('${ApiConstants.activityCancel}/$id');
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? true);
      }
      return ApiResponse.error(parsed.msg ?? '取消参加失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('取消参加失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getNearbyActivities({
    double? longitude,
    double? latitude,
    double distance = 10,
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.activityNearby,
        queryParameters: {
          if (longitude != null) 'longitude': longitude,
          if (latitude != null) 'latitude': latitude,
          'distance': distance,
          'page': page,
          'size': size,
        },
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取附近活动失败'.tr);
    }
  }

  // ========== File Upload ==========
  Future<ApiResponse<String>> uploadFile(
    File file, {
    String type = 'image',
  }) async {
    try {
      final formData = FormData.fromMap({
        'file': await MultipartFile.fromFile(
          file.path,
          filename: file.path.split('/').last,
        ),
        'type': type,
      });
      final resp = await DioClient.post(
        ApiConstants.uploadFile,
        data: formData,
        options: Options(contentType: 'multipart/form-data'),
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data?.toString() ?? '');
      }
      return ApiResponse.error(parsed.msg ?? '上传失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('文件上传失败'.tr);
    }
  }

  /// 朋友圈发图上传（POST /im-business/api/file/uploadImage，multipart）。
  /// 返回图片相对 URL（展示时经 ApiConstants 拼全）。
  Future<ApiResponse<String>> uploadImage(File file) async {
    try {
      final formData = FormData.fromMap({
        'file': await MultipartFile.fromFile(
          file.path,
          filename: file.path.split('/').last,
        ),
      });
      final resp = await DioClient.post(
        ApiConstants.uploadImage,
        data: formData,
        options: Options(contentType: 'multipart/form-data'),
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        // review P1-1：服务端 data 是 {url, contentJson, msgFormat, ...} 对象，
        // 必须取 url 字段（参考 user_api.dart 既有解析），不能 toString 整串入库
        final url = parsed.data is Map
            ? (parsed.data as Map)['url']?.toString() ?? ''
            : parsed.data?.toString() ?? '';
        return ApiResponse.success(url);
      }
      return ApiResponse.error(parsed.msg ?? '上传失败'.tr);
    } catch (_) {
      return ApiResponse.error('图片上传失败'.tr);
    }
  }

  // ========== Helpers ==========
  // REQ-FIX-006/007：统一走 parseWebBaseResponse，非 Map 响应不再抛
  // NoSuchMethodError 被吞成「网络异常」。
  ApiResponse<Map<String, dynamic>> _parsePageResponse(dynamic data) {
    final parsed = parseWebBaseResponse(data);
    if (!parsed.ok) {
      return ApiResponse.error(parsed.msg ?? '请求失败'.tr);
    }
    final responseData = parsed.data;
    if (responseData is List) {
      // 服务端直接返回数组，包装成 {records: [...]}
      return ApiResponse<Map<String, dynamic>>.success({
        'records': responseData,
        'total': responseData.length,
      });
    } else if (responseData is Map) {
      return ApiResponse<Map<String, dynamic>>.success(
        Map<String, dynamic>.from(responseData),
      );
    }
    // PP-080：结构既非 List 也非 Map（如 data:null / 字符串 / 数字）——
    // **不静默降级成空**，把实际的类型与内容记进日志，便于发现契约漂移。
    // 保留「成功+空」的返回：对列表接口而言 data:null 是合法的空，
    // 一律改判失败会连正常空态一起破坏；要精确区分需各接口的契约声明。
    error(
      '⚠️ 分页响应结构非预期（既非 List 也非 Map），按空页处理: '
      '${responseData.runtimeType} ${logPreview(responseData.toString())}',
    );
    return ApiResponse<Map<String, dynamic>>.success({
      'records': <dynamic>[],
      'total': 0,
    });
  }

  ApiResponse<dynamic> _parseResponse(dynamic data) {
    final parsed = parseWebBaseResponse(data);
    if (parsed.ok) {
      return ApiResponse.success(parsed.data);
    }
    return ApiResponse.error(parsed.msg ?? '请求失败'.tr);
  }
}
