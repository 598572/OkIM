import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// 任务 8.2（feat-call-robustness-quality）：通话页「重连中」遮罩。
///
/// 用法：作为 Stack 子件插入，[isReconnecting] 为 true 时半透明盖全屏，
/// 提示用户网络波动；重连成功/失败后自动消失。
/// Rx 读取在 Obx build 主体同步执行期间，符合 Obx 订阅语义。
class ReconnectingOverlay extends StatelessWidget {
  const ReconnectingOverlay({super.key, required this.isReconnecting});

  final RxBool isReconnecting;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!isReconnecting.value) return const SizedBox.shrink();
      return Positioned.fill(
        child: Container(
          color: Colors.black54,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 44,
                  height: 44,
                  child: CircularProgressIndicator(color: Colors.white),
                ),
                const SizedBox(height: 16),
                Text(
                  '网络不稳定，正在重连...'.tr,
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}
