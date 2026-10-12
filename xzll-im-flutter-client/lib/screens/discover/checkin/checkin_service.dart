import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_friend_today.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_habit.dart';

/// 打卡服务（D3）：今日状态查询 / 打卡（普通类便于测试注入桩）
class CheckinService {
  /// GET /api/checkin/today：习惯列表 + 今日是否已打卡 + 连续天数
  Future<ApiResponse<List<CheckinHabit>>> getTodayStatus() async {
    try {
      final resp = await DioClient.get(ApiConstants.checkinToday);
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        final list = (parsed.data as List<dynamic>? ?? const [])
            .map((e) => CheckinHabit.fromJson(e as Map<String, dynamic>))
            .toList();
        return ApiResponse.success(list);
      }
      return ApiResponse.error(parsed.msg ?? '获取打卡状态失败');
    } catch (_) {
      return ApiResponse.error('获取打卡状态失败');
    }
  }

  /// POST /api/checkin/do：打卡（重复打卡服务端返回「今天已经打过卡啦」）
  Future<ApiResponse<void>> doCheckin(String habitKey) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.checkinDo,
        data: {'habitKey': habitKey},
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(null);
      }
      return ApiResponse.error(parsed.msg ?? '打卡失败');
    } catch (_) {
      return ApiResponse.error('打卡失败，请稍后重试');
    }
  }

  /// GET /api/checkin/friends/today：好友今日已打卡人数（微信级：替代 mock 好友动态行）
  Future<ApiResponse<int>> getFriendsTodayCount() async {
    try {
      final resp = await DioClient.get(ApiConstants.checkinFriendsToday);
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success((parsed.data as num?)?.toInt() ?? 0);
      }
      return ApiResponse.error(parsed.msg ?? '获取好友打卡数失败');
    } catch (_) {
      return ApiResponse.error('获取好友打卡数失败');
    }
  }

  /// GET /api/checkin/friends/today/detail：好友今日打卡明细（走查 7 轮）
  Future<ApiResponse<List<CheckinFriendToday>>> getFriendsTodayDetail() async {
    try {
      final resp = await DioClient.get(ApiConstants.checkinFriendsTodayDetail);
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        final list = (parsed.data as List<dynamic>? ?? const [])
            .map((e) => CheckinFriendToday.fromJson(e as Map<String, dynamic>))
            .toList();
        return ApiResponse.success(list);
      }
      return ApiResponse.error(parsed.msg ?? '获取好友打卡明细失败');
    } catch (_) {
      return ApiResponse.error('获取好友打卡明细失败');
    }
  }
}
