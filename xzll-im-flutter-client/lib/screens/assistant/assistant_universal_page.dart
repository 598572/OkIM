import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_logic.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_view.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';

/// M3 通用智能助手入口页（作者拍板"一步到位"）：
/// 首页直入、无需先选会话——跨会话聚合提问（scope=ALL）+ 全局待办。
/// 复用助手面板（chatId 置空 = 通用形态：隐藏总结 tab；提问走跨会话授权）。
class AssistantUniversalPage extends StatefulWidget {
  const AssistantUniversalPage({super.key, this.api, this.sseClient});

  /// 供测试注入桩实现
  final AssistantApi? api;

  /// 供测试注入桩实现
  final AssistantSseClient? sseClient;

  @override
  State<AssistantUniversalPage> createState() => _AssistantUniversalPageState();
}

class _AssistantUniversalPageState extends State<AssistantUniversalPage> {
  @override
  void initState() {
    super.initState();
    // 面板视图按 GetView 取逻辑；残留实例（极端时序）强制重建
    if (Get.isRegistered<AssistantPanelLogic>()) {
      Get.delete<AssistantPanelLogic>(force: true);
    }
    Get.put(AssistantPanelLogic(
      chatId: '', // 通用形态：无固定会话
      api: widget.api,
      sseClient: widget.sseClient,
    ));
  }

  @override
  void dispose() {
    if (Get.isRegistered<AssistantPanelLogic>()) {
      Get.delete<AssistantPanelLogic>(force: true);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 面板视图自带 Scaffold/AppBar（通用形态标题自适应「智能助手」），不重复包装
    return const AssistantPanelView();
  }
}
