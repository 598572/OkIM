import 'package:get/get.dart';
import 'circle_detail_controller.dart';

class CircleDetailBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<CircleDetailController>(() => CircleDetailController());
  }
}
