import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'incoming_call_controller.dart';

class IncomingCallView extends GetView<IncomingCallController> {
  const IncomingCallView({super.key});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          controller.reject();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF1a1a2e), Color(0xFF16213e), Color(0xFF0f3460)],
              ),
            ),
            child: Column(
              children: [
                SizedBox(height: 80),
                // 来电类型标签（feat-call-group 7.2：群通话展示群通话邀请标签）
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        controller.isVideo ? Icons.videocam : Icons.call,
                        color: Colors.white70,
                        size: 16,
                      ),
                      SizedBox(width: 6),
                      Text(
                        controller.isGroupCall
                            ? (controller.isVideo ? '群视频通话'.tr : '群语音通话'.tr)
                            : (controller.isVideo ? '视频通话来电'.tr : '语音通话来电'.tr),
                        style: TextStyle(color: Colors.white70, fontSize: 14),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 40),
                // 来电者头像（CH7W-065：OkAvatar 收编——全方形 r24 柔化，
                // 圆形即 CH7W-053 违例；蓝色光晕保留为装饰，
                // 群通话无个人头像语义， groupName 首字符兜底）
                Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.blue.withOpacity(0.3),
                        blurRadius: 30,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                  child: OkAvatar(
                    name: controller.isGroupCall
                        ? controller.groupName
                        : controller.callerName,
                    imageUrl: controller.isGroupCall
                        ? null
                        : controller.callerAvatar,
                    size: OkAvatarSize.full,
                    radius: 24,
                  ),
                ),
                SizedBox(height: 24),
                // 群通话展示群名；单聊展示来电者名称
                Text(
                  controller.isGroupCall
                      ? controller.groupName
                      : controller.callerName,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                // 群通话邀请副标题：XX 邀请你加入群通话（N 人）
                if (controller.isGroupCall) ...[
                  SizedBox(height: 12),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 40),
                    child: Text(
                      controller.groupInviteText,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 16),
                    ),
                  ),
                ],
                SizedBox(height: 12),
                // 倒计时
                Obx(() => Text(
                  '响铃中 @s'.trParams({'s': '${controller.countdown}s'}),
                  style: TextStyle(color: Colors.white54, fontSize: 16),
                )),
                Spacer(),
                // 底部操作按钮
                Padding(
                  padding: EdgeInsets.only(bottom: 60),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      // 拒绝按钮
                      GestureDetector(
                        onTap: () => controller.reject(),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 70,
                              height: 70,
                              decoration: BoxDecoration(
                                color: Colors.red.shade400,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(Icons.call_end, color: Colors.white, size: 32),
                            ),
                            SizedBox(height: 12),
                            Text('拒绝'.tr, style: TextStyle(color: Colors.white70, fontSize: 14)),
                          ],
                        ),
                      ),
                      // 接听按钮
                      Obx(() => GestureDetector(
                        onTap: controller.isConnecting ? null : () => controller.accept(),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 70,
                              height: 70,
                              decoration: BoxDecoration(
                                color: controller.isConnecting
                                    ? Colors.grey
                                    : Colors.green.shade400,
                                shape: BoxShape.circle,
                              ),
                              child: controller.isConnecting
                                  ? SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Icon(Icons.call, color: Colors.white, size: 32),
                            ),
                            SizedBox(height: 12),
                            Text(
                              controller.isConnecting ? '连接中...'.tr : '接听'.tr,
                              style: TextStyle(color: Colors.white70, fontSize: 14),
                            ),
                          ],
                        ),
                      )),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
