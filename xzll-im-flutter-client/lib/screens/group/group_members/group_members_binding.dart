import 'package:get/get.dart';
import 'group_members_logic.dart';

class GroupMembersBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => GroupMembersLogic());
  }
}
