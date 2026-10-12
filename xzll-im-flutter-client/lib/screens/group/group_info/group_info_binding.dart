import 'package:get/get.dart';
import 'group_info_logic.dart';

class GroupInfoBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => GroupInfoLogic());
  }
}
