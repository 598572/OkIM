import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';

class HealthService {
  static final HealthService _instance = HealthService._internal();
  factory HealthService() => _instance;
  HealthService._internal();

  // ========== Medication ==========
  Future<ApiResponse<dynamic>> addMedication(Map<String, dynamic> data) async {
    try {
      final resp = await DioClient.post(ApiConstants.medicationAdd, data: data);
      return _parseResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('添加用药记录失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getMedicationList({
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.medicationList,
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取用药列表失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getMedicationDetail(
    String id,
  ) async {
    try {
      final resp = await DioClient.get('${ApiConstants.medicationDetail}/$id');
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取用药详情失败'.tr);
    }
  }

  Future<ApiResponse<bool>> deleteMedication(String id) async {
    try {
      final resp = await DioClient.delete(
        '${ApiConstants.medicationDelete}/$id',
      );
      final data = resp.data;
      if (data is Map && data['code'] == 1) {
        return ApiResponse.success(data['data'] ?? true);
      }
      return ApiResponse.error(data['msg'] ?? '删除失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('删除用药记录失败'.tr);
    }
  }

  // ========== Health Record ==========
  Future<ApiResponse<dynamic>> addHealthRecord(
    Map<String, dynamic> data,
  ) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.healthRecordAdd,
        data: data,
      );
      return _parseResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('添加健康记录失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getHealthRecordList({
    String? recordType,
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.healthRecordList,
        queryParameters: {
          if (recordType != null) 'recordType': recordType,
          'page': page,
          'size': size,
        },
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取健康记录失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getLatestRecords() async {
    try {
      final resp = await DioClient.get(ApiConstants.healthRecordLatest);
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取最新记录失败'.tr);
    }
  }

  // ========== SOS ==========
  Future<ApiResponse<dynamic>> triggerSos(Map<String, dynamic> data) async {
    try {
      final resp = await DioClient.post(ApiConstants.sosTrigger, data: data);
      return _parseResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('SOS呼叫失败'.tr);
    }
  }

  Future<ApiResponse<bool>> updateSosStatus(Map<String, dynamic> params) async {
    try {
      final resp = await DioClient.put(
        ApiConstants.sosUpdateStatus,
        data: params,
      );
      final data = resp.data;
      if (data is Map && data['code'] == 1) {
        return ApiResponse.success(data['data'] ?? true);
      }
      return ApiResponse.error(data['msg'] ?? '更新失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('更新SOS状态失败'.tr);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getSosHistory({
    int page = 1,
    int size = 20,
  }) async {
    try {
      final resp = await DioClient.get(
        ApiConstants.sosHistory,
        queryParameters: {'page': page, 'size': size},
      );
      return _parsePageResponse(resp.data);
    } catch (e, s) {
      return ApiResponse.error('获取SOS历史失败'.tr);
    }
  }

  // ========== Helpers ==========
  ApiResponse<Map<String, dynamic>> _parsePageResponse(dynamic data) {
    if (data is Map && data['code'] == 1) {
      return ApiResponse<Map<String, dynamic>>.success(
        Map<String, dynamic>.from(
          data['data'] is Map ? data['data'] as Map : {},
        ),
      );
    }
    if (data is Map) {
      return ApiResponse.error(data['msg'] ?? '请求失败'.tr);
    }
    return ApiResponse.error('数据解析失败'.tr);
  }

  ApiResponse<dynamic> _parseResponse(dynamic data) {
    if (data is Map && data['code'] == 1) {
      return ApiResponse.success(data['data']);
    }
    if (data is Map) {
      return ApiResponse.error(data['msg'] ?? '请求失败'.tr);
    }
    return ApiResponse.error('数据解析失败'.tr);
  }
}
