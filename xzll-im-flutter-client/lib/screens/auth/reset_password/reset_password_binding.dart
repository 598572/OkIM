import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/auth/reset_password/reset_password_controller.dart';

/// 忘记密码页绑定（ch7 账号管理）
class ResetPasswordBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<ResetPasswordController>(() => ResetPasswordController());
  }
}
