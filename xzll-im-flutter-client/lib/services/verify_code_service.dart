import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';

class VerifyCodeService {
  VerifyCodeService();

  Future<ApiResponse<bool>> sendCode(String phone) async {
    try {
      final resp = await DioClient.post(
        ApiConstants.sendVerifyCode,
        data: {'phone': phone},
      );
      final parsed = parseWebBaseResponse(resp.data);
      if (parsed.ok) {
        return ApiResponse.success(true);
      }
      return ApiResponse.error(parsed.msg ?? '发送验证码失败'.tr);
    } catch (e, s) {
      return ApiResponse.error('发送验证码失败，请检查网络'.tr);
    }
  }
}
