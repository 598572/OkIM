import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/i18n/app_translations.dart';
import 'package:xzll_im_flutter_client/i18n/locale_controller.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/auth_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import '../constant/app_data.dart';

/// 设置页（照稿 s-settings / renderSettings：分组 cell 重排）。
///
/// 个人信息（头像+名字）/ 账号与安全 / 新消息通知 / 聊天（sheet：背景→装扮中心、
/// 清空全部记录 danger）/ 多语言 sheet 三选一 / 帮助 sheet 3 FAQ /
/// 底部白底红字退出登录（OkAlert.danger → 已有 logout 链路）。
class SettingsPage extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('设置'.tr, style: OkTextStyles.title),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        child: Column(
          children: [
            // 个人信息（头像 + 名字 → s-meinfo）
            _group(_ProfileCell(onTap: () => Get.toNamed(RouterName.meInfo))),
            _group(Column(children: [
              _cell('账号与安全'.tr, onTap: () => Get.toNamed(RouterName.accountSecurity)),
              _cell('新消息通知'.tr,
                  onTap: () => Get.toNamed(RouterName.notificationSettings)),
              _cell('聊天'.tr, onTap: () => _showChatSheet(context)),
            ])),
            _group(Column(children: [
              _cell('多语言'.tr,
                  value: _currentLanguageName(), onTap: () => _showLangSheet(context)),
              _cell('帮助与反馈'.tr, onTap: () => _showHelpSheet(context)),
            ])),
            const SizedBox(height: OkSpacing.s16),
            // 退出登录（照稿：白底红字全宽块）
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: OkSpacing.s16),
              child: SizedBox(
                width: double.infinity,
                child: Material(
                  color: OkColors.surface,
                  borderRadius: BorderRadius.circular(OkRadius.r8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(OkRadius.r8),
                    onTap: () => _confirmLogout(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      child: Center(
                        child: Text('退出登录'.tr,
                            style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: OkColors.danger)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: OkSpacing.s32),
          ],
        ),
      ),
    );
  }

  Widget _group(Widget child) => Container(
        margin: const EdgeInsets.only(bottom: OkSpacing.s8),
        color: OkColors.surface,
        child: child,
      );

  Widget _cell(String label, {String? value, VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s16, vertical: 12),
        decoration: const BoxDecoration(
          border:
              Border(bottom: BorderSide(color: OkColors.divider, width: 0.5)),
        ),
        child: Row(
          children: [
            Expanded(child: Text(label, style: OkTextStyles.body)),
            if (value != null)
              Padding(
                padding: const EdgeInsets.only(right: OkSpacing.s4),
                child:
                    Text(value, style: OkTextStyles.secondary),
              ),
            const Icon(Icons.chevron_right,
                size: 16, color: OkColors.textTertiary),
          ],
        ),
      ),
    );
  }

  /// 当前语言显示名（cell 回显）。LocaleController 未注册（独立测试环境）
  /// 时兜底显示简中，避免 Get.find 抛错。
  String _currentLanguageName() {
    if (!Get.isRegistered<LocaleController>()) {
      return AppTranslations.languageNames[0];
    }
    return Get.find<LocaleController>().displayName;
  }

  void _showChatSheet(BuildContext context) async {
    // 走查9轮：移除「清空全部聊天记录」入口——与聊天页真清空行为不一致
    // （微信无全量清空入口，清空仅在会话内）；保留聊天背景与气泡
    final i = await OkSheet.showActions(context, title: '聊天设置'.tr, actions: [
      OkSheetAction(label: '聊天背景与气泡'.tr, icon: Icons.image_outlined),
    ]);
    if (i == 0) {
      Get.toNamed(RouterName.deco);
    }
  }

  /// 多语言切换（走查12项#2 实锤重写）：原实现只弹「重启后生效」toast——
  /// 无持久化、无翻译资源、GetMaterialApp 未接 locale，是纯 UI 占位。
  /// 现走 LocaleController：Get.updateLocale 立即生效 + SharedPreferences
  /// 持久化，重启后保持。
  void _showLangSheet(BuildContext context) async {
    // 勾选图标反映当前语言（原实现 check 硬编码在第一项，切换后面板勾选假象）
    final current = Get.isRegistered<LocaleController>()
        ? Get.find<LocaleController>().locale.value
        : AppTranslations.zhCN;
    final i = await OkSheet.showActions(
      context,
      title: '多语言'.tr,
      actions: [
        for (var k = 0; k < AppTranslations.supportedLocales.length; k++)
          OkSheetAction(
            label: AppTranslations.languageNames[k],
            icon: AppTranslations.supportedLocales[k] == current
                ? Icons.check
                : Icons.public,
          ),
      ],
    );
    if (i == null) return;
    final target = AppTranslations.supportedLocales[i];
    if (Get.isRegistered<LocaleController>()) {
      final controller = Get.find<LocaleController>();
      if (controller.locale.value == target) return;
      await controller.change(target);
    } else {
      // controller 缺席（异常环境）：至少让本次会话立即生效
      Get.updateLocale(target);
    }
    OkToast.showToast('语言已切换，立即生效'.tr, showIcon: false);
  }

  void _showHelpSheet(BuildContext context) async {
    final answers = {
      0: '在登录页点击「忘记密码」，通过绑定的手机号验证后即可重置。'.tr,
      1: '长按消息选择「撤回」，2 分钟内发出的消息都可以撤回。'.tr,
      2: '前往 设置 → 账号与安全 → 注销账号，提交后 7 天生效。'.tr,
    };
    final i = await OkSheet.showActions(context, title: '帮助与反馈'.tr, actions: [
      OkSheetAction(label: '如何找回密码？'.tr, icon: Icons.lock_outline),
      OkSheetAction(label: '消息发错人了怎么办？'.tr, icon: Icons.schedule),
      OkSheetAction(label: '如何注销账号？'.tr, icon: Icons.logout),
    ]);
    if (i == null) return;
    if (context.mounted) {
      await OkAlert.show(context,
          title: '帮助'.tr, body: answers[i], okLabel: '知道了'.tr);
    }
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final ok = await OkAlert.danger(context,
        title: '退出登录'.tr,
        body: '退出后需要重新验证登录'.tr,
        okLabel: '确定'.tr);
    if (ok == true) await _handleLogout(context);
  }

  /// 处理退出登录（REQ-FIX-009：登出断开 IM WebSocket，链路保持不变）
  Future<void> _handleLogout(BuildContext context) async {
    try {
      Get.dialog(
        Center(
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Theme.of(Get.context!).cardColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('正在退出登录...'.tr),
              ],
            ),
          ),
        ),
        barrierDismissible: false,
      );

      final bool logoutSuccess = await AuthService.logout();

      Get.back();

      // REQ-FIX-009: 断开 IM WebSocket——登出后认证状态与长连接联动
      IMSDKManager.to.disconnect();

      final AppData appData = Get.find<AppData>();
      appData.clearAuthState();

      Get.offAllNamed('/login');

      if (logoutSuccess) {
        Get.snackbar('成功'.tr, '已退出登录'.tr,
            backgroundColor: OkColors.primary, colorText: OkColors.textInverse);
      } else {
        Get.snackbar('警告'.tr, '服务器登出失败，但已清除本地登录状态'.tr,
            backgroundColor: OkColors.warning,
            colorText: OkColors.textInverse);
      }
    } catch (e, s) {
      if (Get.isDialogOpen == true) {
        Get.back();
      }
      Get.snackbar('错误'.tr, '退出登录失败'.tr,
          backgroundColor: OkColors.danger,
          colorText: OkColors.textInverse);
      infoLogoutError(e, s);
    }
  }

  void infoLogoutError(Object e, StackTrace s) {
    // 保持原日志行为占位（原实现依赖 custom_log，此处轻量打印）
    debugPrint('退出登录失败: $e $s');
  }
}

/// 个人信息 cell（头像 + 名字 → s-meinfo）
class _ProfileCell extends StatelessWidget {
  const _ProfileCell({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // ProfileController 可能未注册（如独立进设置页/测试环境）：占位展示，不强制注册
    final controller = Get.isRegistered<ProfileController>()
        ? Get.find<ProfileController>()
        : null;
    if (controller == null) {
      // 控制器未注册：静态占位行（避免空 Obx 抛错）
      return InkWell(onTap: onTap, child: const SizedBox.shrink());
    }
    return InkWell(
      onTap: onTap,
      child: Obx(() {
        final user =
            controller.testUserInfo ?? controller.userInfo.value;
        final name = controller.displayUserFullName.value ??
            user?.userFullName ??
            user?.userName ??
            '';
        return Container(
          padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: 12),
          child: Row(
            children: [
              // CH7W-011：首字符按用户感知字符取（emoji 昵称不截半）由 OkAvatar 兜底
              OkAvatar(
                name: name,
                imageUrl: user?.headImage,
                size: OkAvatarSize.l,
              ),
              const SizedBox(width: OkSpacing.s12),
              Expanded(child: Text('个人信息'.tr, style: OkTextStyles.body)),
              Text(name, style: OkTextStyles.secondary),
              const SizedBox(width: OkSpacing.s4),
              const Icon(Icons.chevron_right,
                  size: 16, color: OkColors.textTertiary),
            ],
          ),
        );
      }),
    );
  }
}
