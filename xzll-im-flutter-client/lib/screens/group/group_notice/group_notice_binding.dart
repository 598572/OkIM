import 'package:get/get.dart';
import 'group_notice_logic.dart';

class GroupNoticeBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => GroupNoticeLogic());
  }
}
