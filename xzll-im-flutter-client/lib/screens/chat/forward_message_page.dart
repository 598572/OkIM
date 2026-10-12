import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/screens/chat/forward_message_view.dart';

/// 转发消息页面 - 作为路由入口
///
/// 打开后立即弹出转发选择器底部弹窗，背景为当前聊天页面。
/// 路由参数: Get.arguments 为 ChatMessage 实例
class ForwardMessagePage extends StatefulWidget {
  const ForwardMessagePage({super.key});

  @override
  State<ForwardMessagePage> createState() => _ForwardMessagePageState();
}

class _ForwardMessagePageState extends State<ForwardMessagePage> {
  @override
  void initState() {
    super.initState();
    // 页面加载后立即弹出转发选择器
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ChatMessage? message = Get.arguments as ChatMessage?;
      if (message != null) {
        ForwardMessageView.show(context, message: message).then((_) {
          // 底部弹窗关闭后返回上一页
          if (mounted) {
            Get.back();
          }
        });
      } else {
        Get.snackbar('错误'.tr, '没有可转发的消息'.tr, snackPosition: SnackPosition.TOP);
        Get.back();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // 透明的中间页面，实际UI由底部弹窗承载
    return const Scaffold(backgroundColor: Colors.transparent);
  }
}
