import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request.dart';
import 'package:xzll_im_flutter_client/models/domain/user_search_result.dart';
import 'package:xzll_im_flutter_client/models/request_model.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';
import '../models/domain/friend.dart';

/// 构造拉黑/取消拉黑接口 URL。
///
/// 服务端 `ImFriendController.blockFriend` 用 `@RequestParam` 接收参数，
/// 必须 query 传参；blackFlag 输出 true/false 字符串（Spring
/// StringToBooleanConverter 可解析），与旧 body 传参（400）区分。
String buildBlockFriendUrl(String friendId, bool blackFlag) {
  return '${FriendService._businessPath}/friend/block?friendId=$friendId&blackFlag=$blackFlag';
}

/// 好友管理服务
class FriendService {
  // 单例模式
  static final FriendService _instance = FriendService._internal();
  factory FriendService() => _instance;
  FriendService._internal();

  // API路径前缀（im-business服务）— DioClient的baseUrl已包含AppConfig.baseUrl
  static const String _businessPath = '/im-business/api';

  AppData get _appData => Get.find<AppData>();

  /// 搜索用户
  Future<ApiResponse<List<UserSearchResult>>> searchUsers(
    UserSearchRequest request,
  ) async {
    try {
      final resp = await DioClient.post(
        '$_businessPath/user/search',
        data: request.toJson(),
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        final list = parsed.data is List ? parsed.data as List<dynamic> : <dynamic>[];
        final users = list
            .map((item) => UserSearchResult.fromJson(item))
            .toList();
        return ApiResponse.success(users);
      }
      return ApiResponse.error(parsed.msg ?? '搜索失败'.tr);
    } catch (e, s) {
      info('搜索用户异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 发送好友申请
  Future<ApiResponse<String>> sendFriendRequest(
    FriendRequestSendRequest request,
  ) async {
    try {
      final resp = await DioClient.post(
        '$_businessPath/friend/request/send',
        data: request.toJson(),
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        final requestId = parsed.data?.toString() ?? '';
        return ApiResponse.success(requestId);
      }
      return ApiResponse.error(parsed.msg ?? '发送好友申请失败'.tr);
    } catch (e, s) {
      info('发送好友申请异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 处理好友申请
  Future<ApiResponse<bool>> handleFriendRequest(
    FriendRequestHandleRequest request,
  ) async {
    try {
      final resp = await DioClient.post(
        '$_businessPath/friend/request/handle',
        data: request.toJson(),
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? false);
      }
      return ApiResponse.error(parsed.msg ?? '处理好友申请失败'.tr);
    } catch (e, s) {
      info('处理好友申请异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 获取好友申请列表
  Future<ApiResponse<List<FriendRequest>>> getFriendRequestList(
    FriendRequestListRequest request,
  ) async {
    try {
      final resp = await DioClient.post(
        '$_businessPath/friend/request/list',
        data: request.toJson(),
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        final list = parsed.data is List ? parsed.data as List<dynamic> : <dynamic>[];
        final requests = list
            .map((item) => FriendRequest.fromJson(item))
            .toList();
        return ApiResponse.success(requests);
      }
      return ApiResponse.error(parsed.msg ?? '获取好友申请列表失败'.tr);
    } catch (e, s) {
      info('获取好友申请列表异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 获取好友列表
  Future<ApiResponse<List<Friend>>> getFriendList(
    FriendListRequest request,
  ) async {
    try {
      final resp = await DioClient.post(
        '$_businessPath/friend/list',
        data: request.toJson(),
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        final list = parsed.data is List ? parsed.data as List<dynamic> : <dynamic>[];
        final friends = list.map((item) => Friend.fromJson(item)).toList();
        return ApiResponse.success(friends);
      }
      return ApiResponse.error(parsed.msg ?? '获取好友列表失败'.tr);
    } catch (e, s) {
      info('获取好友列表异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 删除好友
  Future<ApiResponse<bool>> deleteFriend(String userId, String friendId) async {
    try {
      final resp = await DioClient.post(
        '$_businessPath/friend/delete?friendId=$friendId',
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? false);
      }
      return ApiResponse.error(parsed.msg ?? '删除好友失败'.tr);
    } catch (e, s) {
      info('删除好友异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 拉黑/取消拉黑好友
  Future<ApiResponse<bool>> blockFriend(
    String userId,
    String friendId,
    bool blackFlag,
  ) async {
    try {
      final resp = await DioClient.post(
        buildBlockFriendUrl(friendId, blackFlag),
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? false);
      }
      return ApiResponse.error(parsed.msg ?? '操作失败'.tr);
    } catch (e, s) {
      info('拉黑好友异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 设置好友备注（remark 传空串表示清除备注）
  Future<ApiResponse<bool>> setRemark(
    String userId,
    String friendId,
    String remark,
  ) async {
    try {
      final resp = await DioClient.post(
        '$_businessPath/friend/remark/update'
        '?friendId=$friendId&remark=${Uri.encodeQueryComponent(remark)}',
      );
      final data = resp.data;
      final parsed = parseWebBaseResponse(data);
      if (parsed.ok) {
        return ApiResponse.success(parsed.data ?? false);
      }
      return ApiResponse.error(parsed.msg ?? '设置备注失败'.tr);
    } catch (e) {
      info('设置好友备注异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 获取我收到的好友申请列表（待处理）
  Future<ApiResponse<List<FriendRequest>>> getReceivedRequests(
    String userId,
  ) async {
    final request = FriendRequestListRequest(
      userId: userId,
      requestType: 2, // 我收到的申请
      currentPage: 1,
      pageSize: 100,
    );
    return getFriendRequestList(request);
  }

  /// 获取我发出的好友申请列表
  Future<ApiResponse<List<FriendRequest>>> getSentRequests(
    String userId,
  ) async {
    final request = FriendRequestListRequest(
      userId: userId,
      requestType: 1, // 我发出的申请
      currentPage: 1,
      pageSize: 100,
    );
    return getFriendRequestList(request);
  }

  /// 接受好友申请
  Future<ApiResponse<bool>> acceptFriendRequest(
    String requestId,
    String userId,
  ) async {
    final request = FriendRequestHandleRequest(
      requestId: requestId,
      userId: userId,
      handleResult: 1, // 同意
    );
    return handleFriendRequest(request);
  }

  /// 拒绝好友申请
  Future<ApiResponse<bool>> rejectFriendRequest(
    String requestId,
    String userId,
  ) async {
    final request = FriendRequestHandleRequest(
      requestId: requestId,
      userId: userId,
      handleResult: 2, // 拒绝
    );
    return handleFriendRequest(request);
  }

  /// 快速搜索用户（常用功能封装）
  Future<ApiResponse<List<UserSearchResult>>> quickSearchUsers(
    String keyword,
    String currentUserId,
  ) async {
    final request = UserSearchRequest(
      keyword: keyword,
      searchType: 2, // 模糊搜索
      currentUserId: currentUserId,
      currentPage: 1,
      pageSize: 20,
    );
    return searchUsers(request);
  }
}
