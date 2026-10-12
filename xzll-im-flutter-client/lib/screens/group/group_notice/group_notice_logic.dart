import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/utils/time_utils.dart';

/// 群公告独立展示页逻辑（分片 4）。
///
/// 数据由 group_info 页通过路由参数传入（公告全文、群信息 updateTime、
/// 当前用户角色），本页不重复拉接口；编辑走 UserApi.updateGroupInfo。
class GroupNoticeLogic extends GetxController {
  /// 群组ID
  String groupId = '';

  /// 公告全文
  final RxString notice = ''.obs;

  /// 公告展示时间（服务端无公告专属时间字段，取群信息 updateTime 兜底）
  final Rxn<DateTime> noticeTime = Rxn<DateTime>();

  /// 当前用户是否群主
  final RxBool isOwner = false.obs;

  /// 当前用户是否管理员
  final RxBool isAdmin = false.obs;

  /// 是否有编辑入口（群主/管理员）
  bool get canEdit => isOwner.value || isAdmin.value;

  @override
  void onInit() {
    super.onInit();
    final raw = Get.arguments;
    final args = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    groupId = args['groupId']?.toString() ?? '';
    notice.value = args['notice']?.toString() ?? '';
    noticeTime.value = TimeUtils.parseServerDateTime(args['updateTime']);
    isOwner.value = args['isOwner'] == true;
    isAdmin.value = args['isAdmin'] == true;
  }

  /// 编辑公告（群主/管理员；与 group_info 页编辑对话框行为一致）
  Future<void> editNotice() async {
    if (!canEdit) {
      Get.snackbar('提示'.tr, '只有群主或管理员可以修改群公告'.tr);
      return;
    }

    final TextEditingController controller = TextEditingController(
      text: notice.value,
    );

    final newNotice = await Get.dialog<String>(
      AlertDialog(
        title: Text('修改群公告'.tr),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: '请输入群公告'.tr,
            border: OutlineInputBorder(),
          ),
          maxLines: 5,
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text('取消'.tr)),
          TextButton(
            onPressed: () => Get.back(result: controller.text.trim()),
            child: Text('确定'.tr),
          ),
        ],
      ),
    );

    if (newNotice == null) return;

    try {
      info('🚀 正在修改群公告: $groupId');
      final success = await UserApi.updateGroupInfo(
        groupId: groupId,
        notice: newNotice,
      );

      if (success) {
        notice.value = newNotice;
        noticeTime.value = DateTime.now();
        info('✅ 修改群公告成功');
        Get.snackbar('成功'.tr, '群公告已修改'.tr);
      } else {
        error('❌ 修改群公告失败');
        Get.snackbar('错误'.tr, '修改群公告失败'.tr);
      }
    } catch (e, s) {
      error('❌ 修改群公告异常: $e', s);
      Get.snackbar('错误'.tr, '修改群公告异常: @x'.trParams({'x': '$e'}));
    }
  }
}
