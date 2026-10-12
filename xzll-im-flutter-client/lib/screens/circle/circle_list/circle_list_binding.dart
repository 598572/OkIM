import 'package:get/get.dart';
import 'circle_list_controller.dart';

class CircleListBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<CircleListController>(() => CircleListController());
  }
}
