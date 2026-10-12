import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/device_info.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';

/// 设备管理服务（S5）：设备列表 / 单设备下线（普通类便于测试注入桩）
class DeviceService {
  /// GET /api/device/list：当前账号全部登录设备
  Future<ApiResponse<List<DeviceInfo>>> listDevices() async {
    try {
      final resp = await DioClient.get(ApiConstants.deviceList);
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        final list = (parsed.data as List<dynamic>? ?? const [])
            .map((e) => DeviceInfo.fromJson(e as Map<String, dynamic>))
            .toList();
        return ApiResponse.success(list);
      }
      return ApiResponse.error(parsed.msg ?? '获取设备列表失败'.tr);
    } catch (_) {
      return ApiResponse.error('获取设备列表失败'.tr);
    }
  }

  /// POST /api/device/offline：踢下线指定设备（body: {deviceTypeCode}，仅删该设备 token）
  Future<ApiResponse<void>> offline(int deviceTypeCode) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.deviceOffline,
        data: {'deviceTypeCode': deviceTypeCode},
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(null);
      }
      return ApiResponse.error(parsed.msg ?? '下线失败'.tr);
    } catch (_) {
      return ApiResponse.error('下线失败，请稍后重试'.tr);
    }
  }
}
