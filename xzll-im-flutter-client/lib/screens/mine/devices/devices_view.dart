import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/device_info.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/mine/devices/devices_controller.dart';
import 'package:xzll_im_flutter_client/services/auth_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';

/// 我的设备（S5 微信级：服务端设备列表 + 在线态 + 单设备下线）。
///
/// 当前设备 = deviceTypeCode 与本机一致的行（在线胶囊绿点），下线走本机登出链路；
/// 其余设备按在线/离线态展示，「下线」确认后调 offline 接口真踢线。
class DevicesView extends GetView<DevicesController> {
  const DevicesView({super.key});

  String get _osLabel {
    if (kIsWeb) return 'Web';
    return Platform.isIOS ? 'iOS' : 'Android';
  }

  Future<void> _logoutCurrent(BuildContext context) async {
    final ok = await OkAlert.danger(
      context,
      title: '下线当前设备'.tr,
      body: '下线后将退出登录，需要重新验证登录'.tr,
      okLabel: '退出登录'.tr,
    );
    if (ok != true) return;
    try {
      await AuthService.logout();
    } finally {
      IMSDKManager.to.disconnect();
      Get.find<AppData>().clearAuthState();
      Get.offAllNamed(RouterName.login);
    }
  }

  Future<void> _kickDevice(BuildContext context, DeviceInfo device) async {
    final ok = await OkAlert.danger(
      context,
      title: '下线该设备'.tr,
      body: '「@name」将退出登录，需要重新验证登录'
          .trParams({'name': device.displayName}),
      okLabel: '下线'.tr,
    );
    if (ok != true) return;
    final success = await controller.offline(device);
    if (!context.mounted) return;
    OkToast.showToast(
        success
            ? '已下线「@name」'.trParams({'name': device.displayName})
            : '下线失败，请稍后重试'.tr,
        err: !success);
  }

  IconData _deviceIcon(int code) {
    switch (code) {
      case 1:
      case 2:
        return Icons.smartphone;
      case 3:
        return Icons.laptop_mac;
      default:
        return Icons.devices_other;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('我的设备'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Obx(() {
        if (controller.isLoading.value && controller.devices.isEmpty) {
          return const OkPageStates(
            state: OkPageState.loading,
            child: SizedBox.shrink(),
          );
        }
        if (controller.loadFailed.value && controller.devices.isEmpty) {
          return OkPageStates(
            state: OkPageState.failed,
            failedTitle: '设备列表加载失败'.tr,
            failedSubtitle: '请检查网络设置后重试'.tr,
            onRetry: controller.load,
            child: const SizedBox.shrink(),
          );
        }
        final devices = controller.devices;
        final currentMatches =
            devices.where((d) => d.deviceTypeCode == controller.currentDeviceCode);
        final current = currentMatches.isNotEmpty
            ? currentMatches.first
            : DeviceInfo(
                deviceTypeCode: controller.currentDeviceCode,
                osLabel: _osLabel,
                online: true,
              );
        final others =
            devices.where((d) => d.deviceTypeCode != controller.currentDeviceCode);
        return ListView(
          children: [
            _SectionHeader(title: '当前设备'.tr),
            _DeviceCell(
              device: current,
              isCurrent: true,
              subtitle: '当前设备 · @os'.trParams({
                'os': current.osLabel.isNotEmpty ? current.osLabel : _osLabel
              }),
              icon: _deviceIcon(current.deviceTypeCode),
              onOffline: () => _logoutCurrent(context),
            ),
            _SectionHeader(title: '其他设备'.tr),
            if (others.isEmpty)
              const _EmptyOthers()
            else
              ...others.map((d) => _DeviceCell(
                    device: d,
                    isCurrent: false,
                    subtitle: d.osLabel.isNotEmpty
                        ? d.osLabel
                        : (d.online ? '在线'.tr : '离线'.tr),
                    icon: _deviceIcon(d.deviceTypeCode),
                    onOffline: () => _kickDevice(context, d),
                  )),
            // NP-12：补齐原型的下线后果提示（S5 footer）
            const _FooterHint(),
          ],
        );
      }),
    );
  }
}

/// 分组标题（照稿 .cell.grow-label 同款：surface 底 + 上方细分隔线）
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
          OkSpacing.s16, OkSpacing.s12, OkSpacing.s16, OkSpacing.s8),
      color: OkColors.bgPage,
      child: Text(title, style: OkTextStyles.secondary.copyWith(fontSize: 13)),
    );
  }
}

/// 设备行：图标 + 名称 + 在线/离线态 + 下线按钮
class _DeviceCell extends StatelessWidget {
  const _DeviceCell({
    required this.device,
    required this.isCurrent,
    required this.subtitle,
    required this.icon,
    required this.onOffline,
  });

  final DeviceInfo device;
  final bool isCurrent;
  final String subtitle;
  final IconData icon;
  final VoidCallback onOffline;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.surface,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s16, vertical: 12),
        decoration: const BoxDecoration(
          border: Border(
              bottom: BorderSide(color: OkColors.divider, width: 0.5)),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: OkColors.bgPress,
                borderRadius: BorderRadius.circular(OkRadius.r8),
              ),
              child: Icon(icon, size: 20, color: OkColors.textSecondary),
            ),
            const SizedBox(width: OkSpacing.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(device.displayName,
                            style: OkTextStyles.body,
                            overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: OkSpacing.s4),
                      if (device.online)
                        // 在线胶囊（照稿绿点胶囊）
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: OkColors.primarySoft,
                            borderRadius:
                                BorderRadius.circular(OkRadius.pill),
                          ),
                          child: Text('在线'.tr,
                              style: OkTextStyles.micro.copyWith(
                                  fontSize: 10,
                                  color: OkColors.primaryInk)),
                        )
                      else
                        Text('离线'.tr,
                            style: OkTextStyles.micro.copyWith(
                                fontSize: 10,
                                color: OkColors.textTertiary)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: OkTextStyles.micro.copyWith(
                          fontSize: 11, color: OkColors.textTertiary)),
                ],
              ),
            ),
            OutlinedButton(
              onPressed: onOffline,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                side: const BorderSide(
                    color: OkColors.dividerStrong, width: 0.5),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(OkRadius.r6)),
              ),
              child: Text('下线'.tr,
                  style: TextStyle(
                      fontSize: 13, color: OkColors.textPrimary)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 其他设备空态（照稿：暂无其他设备）
class _EmptyOthers extends StatelessWidget {
  const _EmptyOthers();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
          horizontal: OkSpacing.s16, vertical: OkSpacing.s24),
      color: OkColors.surface,
      child: Text('暂无其他设备'.tr,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: OkColors.textTertiary)),
    );
  }
}

/// 底部提示（NP-12：原型 S5 footer——下线的后果要让用户看见）
class _FooterHint extends StatelessWidget {
  const _FooterHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(OkSpacing.s16, OkSpacing.s24, OkSpacing.s16, OkSpacing.s24),
      child: Text(
        '下线设备后，该设备需要重新扫码登录'.tr,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: OkColors.textTertiary),
      ),
    );
  }
}
