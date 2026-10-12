import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/kankan/kankan_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';

/// 看一看（微信级：删 mock 种子后无内容源，整页空态 + 登记文案，
/// 待服务端内容表接入后恢复列表）。
class KankanView extends GetView<KankanController> {
  const KankanView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('看一看'.tr, style: OkTextStyles.title),
        centerTitle: true,
        backgroundColor: OkColors.bgPage,
      ),
      body: OkPageStates(
        state: OkPageState.empty,
        empty: OkEmptyData(
          icon: Icons.visibility_outlined,
          title: '暂无内容'.tr,
          subtitle: '看一看内容服务建设中，敬请期待'.tr,
        ),
        child: const SizedBox.shrink(),
      ),
    );
  }
}
