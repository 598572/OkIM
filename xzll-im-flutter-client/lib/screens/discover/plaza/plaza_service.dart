import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_group.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_request.dart';

/// 群广场服务（D4）：推荐群列表 / 主动加群（普通类便于测试注入桩）
class PlazaService {
  /// GET /api/plaza/groups：推荐群列表（服务端按分类聚合 im_group 数据）
  Future<ApiResponse<List<PlazaGroup>>> listGroups() async {
    try {
      final resp = await DioClient.get(ApiConstants.plazaGroups);
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        final list = (parsed.data as List<dynamic>? ?? const [])
            .map((e) => PlazaGroup.fromJson(e as Map<String, dynamic>))
            .toList();
        return ApiResponse.success(list);
      }
      return ApiResponse.error(parsed.msg ?? '获取推荐群失败');
    } catch (_) {
      return ApiResponse.error('获取推荐群失败');
    }
  }

  /// POST /api/plaza/join：提交加群申请（审核制：群主同意后才入群）
  Future<ApiResponse<void>> join(String groupId, {String? message}) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.plazaJoin,
        data: {'groupId': groupId, if (message != null) 'message': message},
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(null);
      }
      return ApiResponse.error(parsed.msg ?? '加入失败'.tr);
    } catch (_) {
      return ApiResponse.error('加入失败，请稍后重试'.tr);
    }
  }

  /// GET /api/plaza/join/mine：我发出的加群申请列表
  Future<ApiResponse<List<PlazaJoinRequest>>> myJoinRequests() async {
    try {
      final resp = await DioClient.get(ApiConstants.plazaJoinMine);
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        final list = (parsed.data as List<dynamic>? ?? const [])
            .map((e) => PlazaJoinRequest.fromJson(e as Map<String, dynamic>))
            .toList();
        return ApiResponse.success(list);
      }
      return ApiResponse.error(parsed.msg ?? '获取申请记录失败');
    } catch (_) {
      return ApiResponse.error('获取申请记录失败');
    }
  }

  /// GET /api/plaza/join/requests?groupId=：群主查某群的待审申请列表
  Future<ApiResponse<List<PlazaJoinRequest>>> joinRequests(String groupId) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.plazaJoinRequests,
        queryParameters: {'groupId': groupId},
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        final list = (parsed.data as List<dynamic>? ?? const [])
            .map((e) => PlazaJoinRequest.fromJson(e as Map<String, dynamic>))
            .toList();
        return ApiResponse.success(list);
      }
      return ApiResponse.error(parsed.msg ?? '获取待审申请失败');
    } catch (_) {
      return ApiResponse.error('获取待审申请失败');
    }
  }

  /// POST /api/plaza/join/handle：审批申请（同意/拒绝）
  Future<ApiResponse<void>> handleJoin(String requestId,
      {required bool approve}) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.plazaJoinHandle,
        data: {'requestId': requestId, 'approve': approve},
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(null);
      }
      return ApiResponse.error(parsed.msg ?? '操作失败');
    } catch (_) {
      return ApiResponse.error('操作失败，请稍后重试');
    }
  }

  /// GET /api/plaza/join/pending-count：我是群主的群待审申请总数（badge）
  Future<ApiResponse<int>> pendingCount() async {
    try {
      final resp = await DioClient.get(ApiConstants.plazaJoinPendingCount);
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        final count = parsed.data is int ? parsed.data as int : 0;
        return ApiResponse.success(count);
      }
      return ApiResponse.error(parsed.msg ?? '获取待审数失败');
    } catch (_) {
      return ApiResponse.error('获取待审数失败');
    }
  }
}
