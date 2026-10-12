import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_controller.dart';

class CheckinBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => CheckinController());
  }
}
