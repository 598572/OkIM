import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_logic.dart';

class GlobalSearchBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => GlobalSearchLogic());
  }
}
