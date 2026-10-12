import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/kankan/kankan_controller.dart';

class KankanBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => KankanController());
  }
}
