import 'package:get/get.dart';
import 'activity_create_controller.dart';

class ActivityCreateBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<ActivityCreateController>(() => ActivityCreateController());
  }
}
