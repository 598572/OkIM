import 'dart:async';

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/i18n/app_translations.dart';
import 'package:xzll_im_flutter_client/i18n/locale_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_theme.dart';
import 'package:xzll_im_flutter_client/theme/theme_controller.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/router/router_pages.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/services/mobpush_service.dart';
import 'package:xzll_im_flutter_client/services/badge_service.dart';
import 'package:xzll_im_flutter_client/services/message_notification_service.dart';
import 'package:xzll_im_flutter_client/services/keep_alive_service.dart';
import 'package:xzll_im_flutter_client/services/chat_background_service.dart';
import 'package:xzll_im_flutter_client/repository/auth_repository.dart';
import 'package:xzll_im_flutter_client/repository/impl/auth_repository_impl.dart';
import 'package:xzll_im_flutter_client/services/livekit_service.dart';
import 'package:xzll_im_flutter_client/services/call_audio_service.dart';
import 'package:xzll_im_flutter_client/services/call_manager_service.dart';
import 'package:xzll_im_flutter_client/services/location_report_service.dart';

import 'constant/custom_log.dart';
import 'models/enum/web_socket_status.dart';

// 应用程序入口
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // fix-client-ui-quality P0-1.2：全局错误捕获，把 exception + stack 落 logcat
  // （不再只渲染红屏、logcat 无 stack，导致调试全靠截图）
  FlutterError.onError = (details) {
    error('FlutterError: ${details.exceptionAsString()}', details.stack);
  };
  PlatformDispatcher.instance.onError = (exception, stack) {
    error('PlatformError: $exception', stack);
    return true;
  };

  // fix-client-ui-quality P0：runZonedGuarded 兜底 zone 内未捕获的异步异常
  // （FlutterError/PlatformDispatcher 只管 framework + 平层级；Future 链里未 await
  // 或 isolate 抛出的异步异常靠 zone 兜底，统一落 logcat 带 stack）
  runZonedGuarded(
    () async {
      await initServices();
      runApp(const XzllImClient());
    },
    (Object e, StackTrace s) {
      error('ZoneError: $e', s);
    },
  );
}

/// 初始化服务
Future<void> initServices() async {
  info('🔧 初始化服务...');

  // macOS/Windows/Linux 桌面端：sqflite 需 FFI 工厂（本地库/缓存全依赖）
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    info('✅ 桌面端 sqflite FFI 工厂已启用');
  }

  // Web 端：sqflite 走 sqlite3 wasm（OPFS/IndexedDB），SDK 本地库零改动可用
  if (kIsWeb) {
    databaseFactory = databaseFactoryFfiWeb;
    info('✅ Web 端 sqflite wasm 工厂已启用');
  }

  // 初始化日志文件落盘（失败仅回退控制台，不阻塞启动）
  await initLogging();

  // 注册ThemeController（暗黑模式）
  Get.put(ThemeController());
  info('✅ ThemeController 已注册');

  // 注册LocaleController（走查12项#2 多语言：持久化 + updateLocale 立即生效）
  Get.put(LocaleController());
  await Get.find<LocaleController>().ensureLoaded();
  info('✅ LocaleController 已注册并加载语言偏好');

  // 注册AppData
  Get.put(AppData());
  info('✅ AppData 已注册');

  // PP-056 补钉（2026-09-20）：AuthRepository 必须全程可用。
  // 原先只在 splash_logic.onInit 里 Get.lazyPut（无 fenix），
  // `Get.offAllNamed(home)` 替换 splash 路由后该注册被回收，
  // 运行期 AuthInterceptor 需要刷新 token 时 isRegistered=false
  // → 无法刷新、直接清登录态回登录页（真机实锤：
  // 「⚠️ [Dio] AuthRepository 未注册，跳过刷新」）。
  Get.lazyPut<AuthRepository>(() => AuthRepositoryImpl(), fenix: true);
  info('✅ AuthRepository 已注册（fenix，PP-056）');

  // 注册IMSDKManager
  final imSdkManager = Get.put(IMSDKManager());
  await imSdkManager.init();
  info('✅ IMSDKManager 已注册');

  if (kIsWeb) {
    // Web 端服务降级：原生推送/保活/角标/本地通知依赖平台插件，
    // 浏览器无对应实现（MissingPluginException），注册即抛错。
    // Web 限制清单：媒体发送（SDK 上传走 dart:io）、离线推送、保活、角标、位置上报。
    // 注意：ChatBackgroundService 仅用 shared_preferences（web 安全），
    // 且聊天页 build 硬引用它，必须在 web 注册（否则聊天页灰屏）。
    info('🌐 Web 端：跳过原生插件服务（MobPush/Badge/本地通知/保活）');
  } else {
    // 注册MobPush推送服务
    final mobPushService = Get.put(MobPushService());
    await mobPushService.init();
    info('✅ MobPushService 已注册');

    // 注册BadgeService（App图标角标未读数）
    Get.put(BadgeService());
    // CH7W-003（进程活着档）：退后台收消息弹本地系统通知（与 MobPush 离线通道互补）
    Get.put(MessageNotificationService());
    // CH7W-003 保活 A+B：前台服务（登录态驱动起停）+ 电池优化一次性引导
    KeepAliveService.bindLoginState(Get.find<AppData>());
    info('✅ BadgeService 已注册');
  }

  // 注册聊天背景服务（全平台注册：web 安全；聊天页 build 硬依赖）
  Get.put(ChatBackgroundService());
  info('✅ ChatBackgroundService 已注册');

  // 注册LiveKit音视频服务
  Get.put(LiveKitService());
  info('✅ LiveKitService 已注册');

  // 注册通话音效服务
  Get.put(CallAudioService());
  info('✅ CallAudioService 已注册');

  // 注册通话管理服务
  Get.put(CallManagerService());
  info('✅ CallManagerService 已注册');

  info('🎉 所有服务初始化完成');
}

class XzllImClient extends StatefulWidget {
  const XzllImClient({super.key});

  @override
  State<XzllImClient> createState() => _XzllImClientState();
}

class _XzllImClientState extends State<XzllImClient>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    info("✅ XzllImClient 已初始化，开始监听应用生命周期");

    // ch7「附近的人搜不到别人」修复：启动后延迟 15s 静默上报一次位置
    // （等 IM 连接建立；权限未授予/失败静默吞掉，不打断用户）
    unawaited(LocationReportService.instance.scheduleStartupReport());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    info("📱 应用生命周期状态变化: ${state.name}");

    switch (state) {
      case AppLifecycleState.resumed:
        // 应用回到前台
        info("✅ 应用已回到前台");
        _onAppResumed();
        break;

      case AppLifecycleState.inactive:
        // 应用处于不活动状态（如来电、系统弹窗等）
        info("⚠️ 应用处于不活动状态");
        // 不做任何操作，保持连接
        break;

      case AppLifecycleState.paused:
        // 应用进入后台（按Home键）
        info("⏸️ 应用已进入后台");
        _onAppPaused();
        break;

      case AppLifecycleState.detached:
        // 应用即将被系统终止
        info("🛑 应用即将终止");
        _onAppDetached();
        break;

      case AppLifecycleState.hidden:
        // 应用被隐藏（较新的Flutter版本）
        info("👻 应用已被隐藏");
        // 不做任何操作，保持连接
        break;
    }
  }

  /// 应用回到前台时的处理
  void _onAppResumed() {
    // 应用回到前台，检查SDK连接状态
    info("🔄 应用回到前台，检查连接状态");

    try {
      // ✅ 通知SDK应用回到前台
      if (Get.isRegistered<IMSDKManager>()) {
        Get.find<IMSDKManager>().setAppInBackground(false);
      }

      // 检查WebSocket连接状态
      final wsStatus = AppEvent.webSocketStatus.value;
      info("   当前WebSocket状态: ${wsStatus.name}");

      // 如果连接断开，尝试重连
      if (wsStatus != WebSocketStatus.connected) {
        info("   ⚠️ WebSocket未连接，尝试重连");
        if (Get.isRegistered<IMSDKManager>() && IMSDKManager.to.isInitialized) {
          IMSDKManager.to.connect();
        }
      } else {
        info("   ✅ WebSocket已连接");
      }

      // ch7：回到前台时按 30 分钟节流静默上报位置（不弹权限弹窗）
      unawaited(LocationReportService.instance.onAppResumed());
    } catch (e, s) {
      error("❌ 检查WebSocket状态失败: $e", s);
    }
  }

  /// 应用进入后台时的处理
  void _onAppPaused() {
    // 应用进入后台，保持SDK连接以接收消息推送
    info("💡 应用进入后台，保持SDK连接以接收消息推送");

    try {
      if (Get.isRegistered<IMSDKManager>()) {
        Get.find<IMSDKManager>().setAppInBackground(true);
      }
    } catch (e, s) {
      error("❌ 通知SDK服务失败: $e", s);
    }

    // 打印当前WebSocket状态
    final wsStatus = AppEvent.webSocketStatus.value;
    info("   当前WebSocket状态: ${wsStatus.name}");
    info("   ✅ 连接将保持活跃");
  }

  /// 应用即将终止时的处理
  void _onAppDetached() {
    // 应用即将被系统终止，此时可以清理资源
    info("🧹 应用即将终止，清理资源");
    // 这里可以添加清理逻辑，但通常不需要手动断开WebSocket
    // 因为进程终止时会自动断开所有连接
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: 'OkIM',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: Get.find<ThemeController>().themeMode.value,
      // 走查12项#2 多语言：挂翻译表 + 启动 locale + 缺失 key 回落简中
      translations: AppTranslations(),
      locale: Get.find<LocaleController>().locale.value,
      fallbackLocale: AppTranslations.zhCN,
      getPages: RouterPages.pages,
      initialRoute: RouterName.splash,
    );
  }
}
