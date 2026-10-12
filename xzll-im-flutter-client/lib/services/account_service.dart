import 'package:dio/dio.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';

/// 账号安全服务（ch7 账号管理：忘记密码重置 / 修改密码 / 注销账号）
class AccountService {
  AccountService();

  /// 忘记密码——手机号 + 短信验证码重置
  Future<ApiResponse<bool>> resetPasswordByPhone({
    required String phone,
    required String verifyCode,
    required String newPassword,
  }) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.resetPasswordByPhone,
        data: {
          'phone': phone,
          'verifyCode': verifyCode,
          'newPassword': newPassword,
        },
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(true);
      }
      return ApiResponse.error(parsed.msg ?? '密码重置失败');
    } catch (e, s) {
      return ApiResponse.error('密码重置失败，请检查网络');
    }
  }

  /// 修改密码（已登录，旧密码验证）
  /// SEC-16: 凭据迁移出 URL query（CWE-598）——改走 JSON body，服务端 body 优先双读。
  Future<ApiResponse<bool>> changePassword({
    required String userId,
    required String oldPassword,
    required String newPassword,
  }) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.changePassword,
        // SEC-16: 凭据走请求体，不再落入网关/代理访问日志
        data: {
          'userId': userId,
          'oldPassword': oldPassword,
          'newPassword': newPassword,
        },
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(true);
      }
      return ApiResponse.error(parsed.msg ?? '密码修改失败');
    } catch (e, s) {
      // 走查12项#3：原样吞成「请检查网络」掩盖了真实状态（真机实锤为网关后
      // Spring Security Basic 的裸 401）。带状态码便于定位；服务端 msg 优先。
      var msg = '密码修改失败，请检查网络';
      if (e is DioException && e.response?.statusCode != null) {
        msg = '密码修改失败（HTTP ${e.response!.statusCode}）';
      }
      return ApiResponse.error(msg);
    }
  }

  /// 注销账号（服务端删用户 + 全端踢线）
  Future<ApiResponse<bool>> deleteAccount() async {
    try {
      final resp = await DioClient.post(ApiConstants.deleteAccount);
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(true);
      }
      return ApiResponse.error(parsed.msg ?? '注销失败');
    } catch (e, s) {
      return ApiResponse.error('注销失败，请检查网络');
    }
  }
}
