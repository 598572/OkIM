import 'package:get/get.dart';
import 'post_list_controller.dart';

class PostListBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<PostListController>(() => PostListController());
  }
}
