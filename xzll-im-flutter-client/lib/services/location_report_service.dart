import 'dart:async';
import 'dart:io' show Platform;

import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../constant/custom_log.dart';
import 'social_service.dart';

/// 位置坐标（与 nearby_controller.NearbyCoords 同构，服务层不依赖 GetX）
typedef LocationCoords = ({double lng, double lat});

/// 节流判定（纯函数，供单测）：
/// - lastReportAt 为 null（从未上报过）→ true
/// - 距上次上报超过 30 分钟 → true
/// - 未超过 → false
bool shouldReportLocation(DateTime? lastReportAt, DateTime now) {
  if (lastReportAt == null) return true;
  return now.difference(lastReportAt) >= const Duration(minutes: 30);
}

/// 「附近的人」上报时机缺陷修复（ch7）：
/// 位置上报原先只在进「附近的人」页面时发生，导致从未打开过该页的
/// 设备在服务端没有位置、别人搜不到。本服务提供静默上报：
/// - 启动延迟 15s 上报一次（等 IM 连接建立）
/// - 回到前台时按 30 分钟节流再报
/// 全程静默失败：权限拒绝/定位失败/网络失败只记日志，不弹任何 UI。
class LocationReportService {
  LocationReportService._();

  static final LocationReportService instance = LocationReportService._();

  /// 依赖注入（单测替换定位/上报实现）
  LocationReportService.forTest({
    Future<LocationCoords?> Function({bool requestPermission})? locateImpl,
    Future<bool> Function(double lng, double lat)? reportImpl,
    Future<LocationCoords?> Function()? lastKnownImpl,
  }) {
    if (locateImpl != null) _locateImpl = locateImpl;
    if (reportImpl != null) _reportImpl = reportImpl;
    if (lastKnownImpl != null) _lastKnownImpl = lastKnownImpl;
  }

  Future<LocationCoords?> Function({bool requestPermission}) _locateImpl =
      _defaultLocate;
  Future<bool> Function(double lng, double lat) _reportImpl = _defaultReport;
  Future<LocationCoords?> Function() _lastKnownImpl = _defaultLastKnown;

  DateTime? _lastReportAt;

  /// 定位。requestPermission=false 时不弹系统权限弹窗（启动/前台静默
  /// 上报用），权限未授予直接返回 null；true 时请求权限（附近的人进页用）。
  static Future<LocationCoords?> _defaultLocate({
    bool requestPermission = false,
  }) async {
    var status = await Permission.locationWhenInUse.status;
    if (!status.isGranted) {
      if (!requestPermission) return null;
      status = await Permission.locationWhenInUse.request();
      if (!status.isGranted) return null;
    }
    try {
      // Dart 层 8s 超时（不依赖原生 timeLimit——小米 fused 不回调原生超时，
      // 实测 35 个位置回调但 Future 不 resolve → 页面无限「定位中」）。
      // 走查12项#4实锤：MIUI 上默认 fused 通道 getCurrentPosition 的 Future
      // 永不 resolve，8s 必超时 → 首次无 lastKnown 缓存即「无法获取定位」。
      // Android 强制 LocationManager 通道（forceLocationManager）绕开 fused。
      final settings = Platform.isAndroid
          ? AndroidSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: const Duration(seconds: 8),
              forceLocationManager: true,
            )
          : const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: Duration(seconds: 8),
            );
      final position = await Geolocator.getCurrentPosition(
        locationSettings: settings,
      ).timeout(const Duration(seconds: 8));
      return (lng: position.longitude, lat: position.latitude);
    } on TimeoutException {
      return null; // 8s 无定位 → 交给 lastKnown 兜底，不卡页面
    }
  }

  /// 上次已知位置（不触发定位、不弹权限弹窗）；权限未授予/无缓存/异常返回 null。
  static Future<LocationCoords?> _defaultLastKnown() async {
    try {
      final status = await Permission.locationWhenInUse.status;
      if (!status.isGranted) return null;
      final position = await Geolocator.getLastKnownPosition();
      if (position == null) return null;
      return (lng: position.longitude, lat: position.latitude);
    } catch (_) {
      return null;
    }
  }

  /// 上次已知位置入口（附近的人页定位失败兜底用）。
  Future<LocationCoords?> lastKnown() => _lastKnownImpl();

  static Future<bool> _defaultReport(double lng, double lat) async {
    final result = await SocialService().reportLocation(lng, lat);
    return result.success;
  }

  /// 定位入口（附近的人页复用）：requestPermission=true 时请求系统权限。
  Future<LocationCoords?> locate({bool requestPermission = false}) =>
      _locateImpl(requestPermission: requestPermission);

  /// 上报入口（附近的人页复用）：成功同样刷新节流时间戳。
  Future<bool> report(double lng, double lat) async {
    final ok = await _reportImpl(lng, lat);
    if (ok) _lastReportAt = DateTime.now();
    return ok;
  }

  /// 静默定位 + 上报一次（不请求权限、不节流、失败只记日志）。
  /// 返回是否上报成功。
  Future<bool> reportOnce() async {
    try {
      var coords = await _locateImpl(requestPermission: false);
      // 定位失败（权限拒绝/8s 超时）→ lastKnown 缓存兜底：小米 fused 实测
      // 收 35 个回调但 Future 不 resolve，getCurrentPosition 永远超时；缓存
      // 位置不触发定位，能让服务端至少有一个近似位置
      coords ??= await _lastKnownImpl();
      if (coords == null) {
        info('[LocationReport] 定位权限未授予或定位失败，跳过静默上报');
        return false;
      }
      final ok = await _reportImpl(coords.lng, coords.lat);
      // 只有成功才刷新节流时间戳：401/网络失败不应挡住后续重试
      if (ok) _lastReportAt = DateTime.now();
      info('[LocationReport] 静默上报位置 ${ok ? '成功' : '失败'} '
          '(lng=${coords.lng}, lat=${coords.lat})');
      return ok;
    } catch (e, s) {
      error('[LocationReport] 静默上报位置异常: $e', s);
      return false;
    }
  }

  /// 回到前台入口：按 30 分钟节流后静默上报。
  Future<void> onAppResumed() async {
    final now = DateTime.now();
    if (!shouldReportLocation(_lastReportAt, now)) return;
    info('[LocationReport] 回到前台且距上次上报超 30 分钟，触发静默上报');
    await reportOnce();
  }

  /// 启动/登录完成后延迟调用（等 IM 连接建立）。
  Future<void> scheduleStartupReport({Duration delay = const Duration(seconds: 15)}) async {
    await Future.delayed(delay);
    // 登录补报已成功上报过则跳过，避免与 scheduleLoginReport 重复
    if (!shouldReportLocation(_lastReportAt, DateTime.now())) {
      info('[LocationReport] 启动延迟上报：近期已上报，节流跳过');
      return;
    }
    info('[LocationReport] 启动延迟上报触发');
    await reportOnce();
  }

  /// 登录成功后补报（MI10 缺陷修复）：重装/重新登录的设备，启动 15s 时
  /// 用户还在登录页 → reportLocation 401 静默失败；登录成功后一直前台
  /// 没有 resume 事件 → 永不触发。此钩子补上这一环：延迟几秒等 token
  /// 生效后静默上报；若近期已成功上报（如启动上报已成功）则节流跳过。
  Future<void> scheduleLoginReport({Duration delay = const Duration(seconds: 4)}) async {
    await Future.delayed(delay);
    if (!shouldReportLocation(_lastReportAt, DateTime.now())) {
      info('[LocationReport] 登录补报：近期已上报，节流跳过');
      return;
    }
    info('[LocationReport] 登录成功后补报位置');
    await reportOnce();
  }
}
