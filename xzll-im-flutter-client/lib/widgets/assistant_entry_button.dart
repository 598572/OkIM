import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';

/// 聊天页「消息助手」入口按钮（E-UX 待办前置，2026-10-07）。
///
/// 图标右上角常显未完成待办数徽标——待办不再只藏在助手面板第三个 tab。
/// 待办是个人全局数据（不限本会话）；拉取失败静默隐藏徽标（不打断聊天主链路），
/// 从助手面板返回后自动刷新。
class AssistantEntryButton extends StatefulWidget {
  const AssistantEntryButton({super.key, required this.chatId});

  final String chatId;

  @override
  State<AssistantEntryButton> createState() => _AssistantEntryButtonState();
}

class _AssistantEntryButtonState extends State<AssistantEntryButton> {
  int _openTodos = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final todos = await AssistantApi().listTodos();
      final open =
          todos.where((t) => ((t['status'] ?? 'OPEN').toString()) == 'OPEN').length;
      if (mounted) {
        setState(() {
          _openTodos = open;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _failed = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Badge(
        isLabelVisible: !_failed && _openTodos > 0,
        label: Text('$_openTodos'),
        child: const Icon(Icons.auto_awesome),
      ),
      tooltip: '消息助手'.tr,
      onPressed: () async {
        await Get.toNamed(
          RouterName.assistantPanel,
          arguments: <String, dynamic>{'chatId': widget.chatId},
        );
        _refresh(); // 面板内确认保存/新增待办后返回即刷新徽标
      },
    );
  }
}
