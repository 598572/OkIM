import 'package:get/get.dart';
import 'circle_create_controller.dart';

class CircleCreateBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<CircleCreateController>(() => CircleCreateController());
  }
}
