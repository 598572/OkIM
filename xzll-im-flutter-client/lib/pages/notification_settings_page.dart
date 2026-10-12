import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/pages/notification_settings_mapper.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// 通知设置页面 - 控制器
class NotificationSettingsController extends GetxController {
  // 总通知开关
  final notificationEnabled = true.obs;

  // 群聊通知开关
  final groupNotificationEnabled = true.obs;

  // C2C（私聊）通知开关
  final c2cNotificationEnabled = true.obs;

  // 免打扰模式
  final doNotDisturbEnabled = false.obs;

  // 免打扰开始时间
  final dndStartTime = '22:00'.obs;

  // 免打扰结束时间
  final dndEndTime = '08:00'.obs;

  // 通知预览样式: 'all'=显示内容, 'title'=仅标题, 'none'=不预览
  final previewStyle = 'all'.obs;

  // 是否正在加载
  final isLoading = false.obs;

  @override
  void onInit() {
    super.onInit();
    _loadSettings();
  }

  /// 从服务端加载通知设置
  Future<void> _loadSettings() async {
    try {
      isLoading.value = true;
      final settings = await UserApi.getNotificationSettings();
      if (settings != null) {
        // REQ-FIX-010：字段契约对齐服务端（pushEnabled 等），映射逻辑见
        // notification_settings_mapper.dart（纯函数、单测覆盖）
        final local = fromServerSettings(settings);
        notificationEnabled.value = local.notificationEnabled;
        groupNotificationEnabled.value = local.groupNotificationEnabled;
        c2cNotificationEnabled.value = local.c2cNotificationEnabled;
        doNotDisturbEnabled.value = local.doNotDisturbEnabled;
        dndStartTime.value = local.dndStartTime;
        dndEndTime.value = local.dndEndTime;
        previewStyle.value = local.previewStyle;
        info('[NotificationSettings] 已加载通知设置');
      }
    } catch (e, s) {
      error('[NotificationSettings] 加载通知设置失败: $e', s);
    } finally {
      isLoading.value = false;
    }
  }

  /// 保存设置到服务端
  Future<void> _saveSettings() async {
    try {
      final settings = buildSettingsUploadPayload(
        NotificationSettingsLocalState(
          notificationEnabled: notificationEnabled.value,
          groupNotificationEnabled: groupNotificationEnabled.value,
          c2cNotificationEnabled: c2cNotificationEnabled.value,
          doNotDisturbEnabled: doNotDisturbEnabled.value,
          dndStartTime: dndStartTime.value,
          dndEndTime: dndEndTime.value,
          previewStyle: previewStyle.value,
        ),
      );

      final success = await UserApi.updateNotificationSettings(settings);
      if (success) {
        info('[NotificationSettings] 通知设置已保存');
      } else {
        error('[NotificationSettings] 通知设置保存失败');
        // CH7W-036：失败反馈统一 OkToast（err 红底叉），不用裸 Get.snackbar
        OkToast.showToast('设置保存失败，请重试'.tr, err: true);
      }
    } catch (e, s) {
      error('[NotificationSettings] 保存通知设置异常: $e', s);
      // CH7W-036：异常不再静默，给用户明确失败反馈
      OkToast.showToast('设置保存失败，请重试'.tr, err: true);
    }
  }

  /// 切换总通知开关
  ///
  /// CH7W-012：仅控制总开关，子开关独立记忆（微信行为）——打开总开关不再
  /// 强制把子开关置 true；关闭总开关时子开关 UI 禁用但记忆值不变，重新开启
  /// 后恢复各自原值，用户关闭过的群聊/私聊通知不被静默改回。
  void toggleNotification(bool value) {
    notificationEnabled.value = value;
    _saveSettings();
  }

  /// 切换群聊通知
  void toggleGroupNotification(bool value) {
    groupNotificationEnabled.value = value;
    _checkMainSwitch();
    _saveSettings();
  }

  /// 切换C2C通知
  void toggleC2CNotification(bool value) {
    c2cNotificationEnabled.value = value;
    _checkMainSwitch();
    _saveSettings();
  }

  /// 切换免打扰
  void toggleDoNotDisturb(bool value) {
    doNotDisturbEnabled.value = value;
    _saveSettings();
  }

  /// 设置通知预览样式
  void setPreviewStyle(String style) {
    previewStyle.value = style;
    _saveSettings();
  }

  /// 设置免打扰开始时间
  void setDndStartTime(String time) {
    dndStartTime.value = time;
    _saveSettings();
  }

  /// 设置免打扰结束时间
  void setDndEndTime(String time) {
    dndEndTime.value = time;
    _saveSettings();
  }

  /// 检查是否需要自动开启/关闭总开关
  void _checkMainSwitch() {
    if (!groupNotificationEnabled.value && !c2cNotificationEnabled.value) {
      notificationEnabled.value = false;
    } else {
      notificationEnabled.value = true;
    }
  }
}

/// 通知设置页面
class NotificationSettingsPage extends StatelessWidget {
  NotificationSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    // 安全获取控制器：已注册则复用，否则注册新实例
    final controller = Get.isRegistered<NotificationSettingsController>()
        ? Get.find<NotificationSettingsController>()
        : Get.put<NotificationSettingsController>(
            NotificationSettingsController(),
          );
    return Scaffold(
      // CH7W-036：AppBar/背景对齐 settings_page 同款 Ok 令牌
      appBar: AppBar(
        title: Text('新消息通知'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      backgroundColor: OkColors.bgPage,
      body: Obx(() {
        if (controller.isLoading.value) {
          return const Center(child: CircularProgressIndicator());
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: OkSpacing.s16),
          child: Column(
            children: [
              // 总通知开关
              _buildSettingsGroup([
                Obx(
                  () => SwitchListTile(
                    title: Text('接收新消息通知'.tr),
                    subtitle: Text('关闭后不再接收任何消息推送'.tr),
                    value: controller.notificationEnabled.value,
                    onChanged: controller.toggleNotification,
                    activeColor: OkColors.primary,
                  ),
                ),
              ]),

              const SizedBox(height: OkSpacing.s24),

              // 分类通知开关
              _buildSettingsGroup([
                Obx(
                  () => SwitchListTile(
                    title: Text('群聊消息通知'.tr),
                    subtitle: Text('接收群组中的新消息推送'.tr),
                    value: controller.groupNotificationEnabled.value,
                    onChanged: controller.notificationEnabled.value
                        ? controller.toggleGroupNotification
                        : null,
                    activeColor: OkColors.primary,
                  ),
                ),
                Divider(height: 1, color: OkColors.divider),
                Obx(
                  () => SwitchListTile(
                    title: Text('私聊消息通知'.tr),
                    subtitle: Text('接收一对一聊天的消息推送'.tr),
                    value: controller.c2cNotificationEnabled.value,
                    onChanged: controller.notificationEnabled.value
                        ? controller.toggleC2CNotification
                        : null,
                    activeColor: OkColors.primary,
                  ),
                ),
              ]),

              const SizedBox(height: OkSpacing.s24),

              // 免打扰设置
              _buildSettingsGroup([
                Obx(
                  () => SwitchListTile(
                    title: Text('免打扰模式'.tr),
                    subtitle: Text(
                      controller.doNotDisturbEnabled.value
                          ? '${controller.dndStartTime.value} - ${controller.dndEndTime.value}'
                          : '开启后在指定时间段内不推送通知'.tr,
                    ),
                    value: controller.doNotDisturbEnabled.value,
                    onChanged: controller.toggleDoNotDisturb,
                    activeColor: OkColors.primary,
                  ),
                ),
                if (controller.doNotDisturbEnabled.value) ...[
                  const Divider(height: 1, color: OkColors.divider),
                  ListTile(
                    title: Text('开始时间'.tr),
                    trailing: Text(
                      controller.dndStartTime.value,
                      style: OkTextStyles.secondary,
                    ),
                    onTap: () => _showTimePicker(
                      context,
                      controller.dndStartTime.value,
                      controller.setDndStartTime,
                    ),
                  ),
                  const Divider(height: 1, color: OkColors.divider),
                  ListTile(
                    title: Text('结束时间'.tr),
                    trailing: Text(
                      controller.dndEndTime.value,
                      style: OkTextStyles.secondary,
                    ),
                    onTap: () => _showTimePicker(
                      context,
                      controller.dndEndTime.value,
                      controller.setDndEndTime,
                    ),
                  ),
                ],
              ]),

              const SizedBox(height: OkSpacing.s24),

              // 通知预览样式
              _buildSettingsGroup([
                Obx(
                  () => ListTile(
                    title: Text('通知预览样式'.tr),
                    subtitle: Text(
                      _getPreviewStyleDesc(controller.previewStyle.value),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right,
                      color: OkColors.textTertiary,
                    ),
                    onTap: () => _showPreviewStyleDialog(context, controller),
                  ),
                ),
              ]),

              const SizedBox(height: OkSpacing.s48),
            ],
          ),
        );
      }),
    );
  }

  /// 构建设置组（CH7W-036：对齐 settings_page 白卡样式，去 Card 阴影）
  Widget _buildSettingsGroup(List<Widget> children) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: OkSpacing.s16),
      color: OkColors.surface,
      child: Column(children: children),
    );
  }

  /// 获取预览样式描述（按样式码派发，非按文案派发；展示文案走 .tr）
  String _getPreviewStyleDesc(String style) {
    switch (style) {
      case 'all':
        return '显示发送者和消息内容'.tr;
      case 'title':
        return '仅显示发送者名称'.tr;
      case 'none':
        return '仅显示"新消息"'.tr;
      default:
        return '显示发送者和消息内容'.tr;
    }
  }

  /// 显示时间选择器
  void _showTimePicker(
    BuildContext context,
    String currentTime,
    Function(String) onTimeSelected,
  ) {
    final parts = currentTime.split(':');
    final initialTime = TimeOfDay(
      hour: int.tryParse(parts[0]) ?? 0,
      minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
    );

    showTimePicker(context: context, initialTime: initialTime).then((
      selectedTime,
    ) {
      if (selectedTime != null) {
        final timeStr =
            '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
        onTimeSelected(timeStr);
      }
    });
  }

  /// 显示预览样式选择对话框
  void _showPreviewStyleDialog(
    BuildContext context,
    NotificationSettingsController controller,
  ) {
    showDialog(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('通知预览样式'.tr),
        children: [
          SimpleDialogOption(
            onPressed: () {
              controller.setPreviewStyle('all');
              Navigator.pop(context);
            },
            child: Obx(
              () => Row(
                children: [
                  Icon(
                    controller.previewStyle.value == 'all'
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: OkColors.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('显示全部'.tr),
                        Text(
                          '显示发送者名称和消息内容'.tr,
                          style: OkTextStyles.caption,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          SimpleDialogOption(
            onPressed: () {
              controller.setPreviewStyle('title');
              Navigator.pop(context);
            },
            child: Obx(
              () => Row(
                children: [
                  Icon(
                    controller.previewStyle.value == 'title'
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: OkColors.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('仅显示标题'.tr),
                        Text(
                          '只显示发送者名称，不显示消息内容'.tr,
                          style: OkTextStyles.caption,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          SimpleDialogOption(
            onPressed: () {
              controller.setPreviewStyle('none');
              Navigator.pop(context);
            },
            child: Obx(
              () => Row(
                children: [
                  Icon(
                    controller.previewStyle.value == 'none'
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: OkColors.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('隐藏内容'.tr),
                        Text(
                          '仅显示"您收到一条新消息"'.tr,
                          style: OkTextStyles.caption,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
