import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/account_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// 账号与安全页（ch7 账号管理）
///
/// 内容：修改密码入口 + 注销账号危险区（红色二次确认）。
class AccountSecurityPage extends StatelessWidget {
  const AccountSecurityPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        backgroundColor: OkColors.bgNav,
        elevation: 0,
        iconTheme: const IconThemeData(color: OkColors.textPrimary),
        title: Text(
          '账号与安全'.tr,
          style: TextStyle(color: OkColors.textPrimary, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 20),

            // 安全设置
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: OkColors.surface,
                borderRadius: BorderRadius.circular(OkRadius.r8),
              ),
              child: ListTile(
                leading: const Icon(Icons.lock_outline, color: OkColors.iconBlue),
                title: Text('修改密码'.tr, style: TextStyle(fontSize: 16)),
                subtitle: Text(
                  '通过旧密码设置新密码'.tr,
                  style: TextStyle(fontSize: 12, color: OkColors.textSecondary),
                ),
                trailing: const Icon(Icons.chevron_right, color: OkColors.textTertiary),
                onTap: () => Get.toNamed(RouterName.changePassword),
              ),
            ),

            const SizedBox(height: 12),

            // 设备管理（review P1：原路由已注册但无入口，s-devices 死路）
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: OkColors.surface,
                borderRadius: BorderRadius.circular(OkRadius.r8),
              ),
              child: ListTile(
                leading: const Icon(Icons.devices, color: OkColors.iconBlue),
                title: Text('设备管理'.tr, style: TextStyle(fontSize: 16)),
                subtitle: Text(
                  '查看登录设备，可下线其他设备'.tr,
                  style: TextStyle(fontSize: 12, color: OkColors.textSecondary),
                ),
                trailing: const Icon(Icons.chevron_right, color: OkColors.textTertiary),
                onTap: () => Get.toNamed(RouterName.devices),
              ),
            ),

            const SizedBox(height: 40),

            // 危险区：注销账号
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: OkColors.surface,
                borderRadius: BorderRadius.circular(OkRadius.r8),
              ),
              child: ListTile(
                leading: const Icon(Icons.delete_outline, color: OkColors.danger),
                title: Text('注销账号'.tr, style: TextStyle(fontSize: 16, color: OkColors.danger)),
                subtitle: Text(
                  '删除全部账号数据，不可恢复'.tr,
                  style: TextStyle(fontSize: 12, color: OkColors.textSecondary),
                ),
                trailing: const Icon(Icons.chevron_right, color: OkColors.textTertiary),
                onTap: () => _showDeleteAccountDialog(context),
              ),
            ),

            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                '注销后将删除你的账号、好友关系、聊天记录与收藏，所有设备将被踢下线。此操作不可恢复。'
                    .tr,
                style: TextStyle(fontSize: 12, color: OkColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 注销账号二次确认（红色危险样式）
  void _showDeleteAccountDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OkRadius.r12)),
        title: Text('注销账号'.tr, style: TextStyle(color: OkColors.danger)),
        content: Text(
          '注销后账号数据将全部删除且不可恢复，确定要注销吗？'.tr,
          style: TextStyle(fontSize: 14),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('取消'.tr)),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _deleteAccount();
            },
            child: Text('确定注销'.tr, style: TextStyle(color: OkColors.danger, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  /// 执行注销：服务端删账号 + 全端踢线 → 清本地状态回登录页
  ///
  /// PP-077：**失败必须留在原页**。原实现无论成败都 disconnect + clearAuthState +
  /// 跳登录页——注销失败时账号其实还在，用户却被强制登出，只能重新登录再来一次；
  /// 与微信「注销失败留在原页可重试」不一致。
  Future<void> _deleteAccount() async {
    try {
      final result = await AccountService().deleteAccount();

      if (!result.success) {
        OkToast.showToast(
          result.message ?? '注销失败，请稍后重试或联系客服'.tr,
          err: true,
        );
        return; // 不清态、不跳转，保留可重试现场
      }

      // 仅成功路径：服务端已删号+全端踢线，本地状态没有保留意义
      if (Get.isRegistered<IMSDKManager>() && IMSDKManager.to.isInitialized) {
        IMSDKManager.to.disconnect();
      }
      Get.find<AppData>().clearAuthState();
      Get.offAllNamed(RouterName.login);
      OkToast.showToast('账号已注销'.tr);
    } catch (e) {
      // 异常同样按失败处理：留在原页
      OkToast.showToast('注销失败，请稍后重试'.tr, err: true);
    }
  }
}
