import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';

/// CH7W-003 保活（A+B，作者拍板）：
/// A 前台服务——常驻通知「OkIM 正在运行」（微信/QQ 同款），进程不被系统
///   冻结，WS 心跳（25s ping）持续，长连接后台存活；
/// B 电池优化引导——登录后首次弹「允许忽略电池优化」系统请求（一次，
///   SP 记忆），配合 MIUI 等厂商省电策略。
/// iOS 无前台服务概念（后台 30s/15min 限制），不启动，后续走 APNs。
class KeepAliveService {
  static const _fgChannelId = 'okim_keepalive';
  static const _fgServiceId = 256;
  static const _batteryHintKey = 'keepalive_battery_hint_done';

  /// 是否应启动保活（纯函数，单测覆盖）：仅 Android + 已登录
  static bool shouldStart({required bool isAndroid, required bool loggedIn}) =>
      isAndroid && loggedIn;

  /// 是否应弹电池优化引导（纯函数）：仅 Android + 首次（SP 未记忆）
  static bool shouldRequestBatteryHint({
    required bool isAndroid,
    required bool alreadyHinted,
  }) =>
      isAndroid && !alreadyHinted;

  /// 订阅登录态自动起停（main 注册后调用一次）。ever 只捕变化，
  /// 缓存登录态场景（启动即已登录）补一次 sync()。
  static void bindLoginState(AppData appData) {
    Future<void> sync() async {
      final loggedIn = appData.user.value.id.isNotEmpty;
      if (shouldStart(isAndroid: Platform.isAndroid, loggedIn: loggedIn)) {
        await start();
        // B：登录后首次电池优化引导（一次）
        await maybeRequestBatteryOptimization();
      } else {
        await stop();
      }
    }

    ever(appData.user, (_) => sync());
    sync();
  }

  static Future<void> start() async {
    try {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: _fgChannelId,
          channelName: '后台保活'.tr,
          channelDescription: '保障消息实时接收（微信同款常驻通知）'.tr,
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
          onlyAlertOnce: true,
          showBadge: false,
        ),
        iosNotificationOptions: const IOSNotificationOptions(
          showNotification: false,
        ),
        foregroundTaskOptions: ForegroundTaskOptions(
          // 保连接不需要周期任务，只要进程活着（nothing 零空转）
          eventAction: ForegroundTaskEventAction.nothing(),
          autoRunOnBoot: true,
          autoRunOnMyPackageReplaced: true,
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
      if (await FlutterForegroundTask.isRunningService) {
        return; // 已在跑（热重载/重进 app）
      }
      await FlutterForegroundTask.startService(
        serviceId: _fgServiceId,
        serviceTypes: [ForegroundServiceTypes.remoteMessaging],
        notificationTitle: 'OkIM 正在运行'.tr,
        notificationText: '保障消息实时接收，点击回到 OkIM'.tr,
      );
      info('[KeepAlive] 前台服务已启动', tag: 'keep_alive');
    } catch (e, s) {
      error('[KeepAlive] 前台服务启动失败: $e\n$s');
    }
  }

  static Future<void> stop() async {
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
        info('[KeepAlive] 前台服务已停止', tag: 'keep_alive');
      }
    } catch (e, s) {
      error('[KeepAlive] 前台服务停止失败: $e\n$s');
    }
  }

  /// B：电池优化引导（登录后调；一次）。系统级「忽略电池优化」请求，
  /// 配合 MIUI 等厂商省电（深层自启动白名单需用户手动，此处系统级兜底）。
  static Future<void> maybeRequestBatteryOptimization() async {
    try {
      if (!Platform.isAndroid) return;
      final sp = await SharedPreferences.getInstance();
      if (!shouldRequestBatteryHint(
        isAndroid: true,
        alreadyHinted: sp.getBool(_batteryHintKey) ?? false,
      )) {
        return;
      }
      final status = await Permission.ignoreBatteryOptimizations.request();
      await sp.setBool(_batteryHintKey, true);
      info('[KeepAlive] 电池优化引导结果: $status', tag: 'keep_alive');
    } catch (e, s) {
      error('[KeepAlive] 电池优化引导失败: $e\n$s');
    }
  }
}
