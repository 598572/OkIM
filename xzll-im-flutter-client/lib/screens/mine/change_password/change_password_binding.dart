import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/mine/change_password/change_password_controller.dart';

/// 修改密码页绑定（ch7 账号与安全）
class ChangePasswordBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<ChangePasswordController>(() => ChangePasswordController());
  }
}
