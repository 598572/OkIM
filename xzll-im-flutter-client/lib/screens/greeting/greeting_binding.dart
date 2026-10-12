import 'package:get/get.dart';
import 'greeting_controller.dart';

class GreetingBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<GreetingController>(() => GreetingController());
  }
}
