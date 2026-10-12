import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_controller.dart';

class PlazaBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => PlazaController());
  }
}
