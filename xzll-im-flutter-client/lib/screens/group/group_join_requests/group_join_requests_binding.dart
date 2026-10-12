import 'package:get/get.dart';
import 'group_join_requests_logic.dart';

class GroupJoinRequestsBinding extends Bindings {
  @override
  void dependencies() {
    final args = Get.arguments;
    Get.lazyPut(
      () => GroupJoinRequestsLogic(
        groupId: args is String ? args : (args?['groupId']?.toString() ?? ''),
      ),
    );
  }
}
