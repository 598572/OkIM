import 'package:get/get.dart';
import 'video_call_controller.dart';

/// 视频通话页面 Binding
class VideoCallBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => VideoCallController());
  }
}
