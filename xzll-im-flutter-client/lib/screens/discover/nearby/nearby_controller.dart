import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/request/social/send_greeting_request.dart';
import 'package:xzll_im_flutter_client/models/social/nearby_user.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/radar_config.dart';
import 'package:xzll_im_flutter_client/services/location_report_service.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// 附近的人定位参数（经纬度）
typedef NearbyCoords = ({double lng, double lat});

/// 连续空页之后是否还应继续翻页（PP-012，纯函数便于钉测）。
///
/// 服务端「先分页后过滤活跃」会让中间页出现空数组，此时不能判定到底；
/// 但连续超过 [maxSkips] 页仍为空就收手，避免无限请求。
bool shouldKeepPagingAfterEmptyPage(int consecutiveEmpty, int maxSkips) {
  if (maxSkips <= 0) return false;
  return consecutiveEmpty < maxSkips;
}

/// 依赖注入签名（供单测替换，绕开定位/网络 IO）
typedef NearbyLocationProvider = Future<NearbyCoords?> Function();
typedef NearbyLocationReporter = Future<bool> Function(double lng, double lat);
typedef NearbyFetcher =
    Future<ApiResponse<List<NearbyUser>>> Function({
      required double? longitude,
      required double? latitude,
      required double distance,
      required int page,
    });

/// 附近的人控制器（ch7 修复：定位接通）
///
/// 进页流程：请求定位权限 → 取经纬度 → 上报 /discovery/location →
/// getNearbyUsers 携带经纬度查询；定位失败/拒绝走空态引导（不报错）。
class NearbyController extends GetxController {
  NearbyController({
    NearbyLocationProvider? locationProvider,
    NearbyLocationReporter? reporter,
    NearbyFetcher? fetcher,
    NearbyLocationProvider? lastKnownProvider,
  }) : _locationProvider = locationProvider ?? _locate,
       _reporter = reporter ?? _report,
       _fetch = fetcher ?? _fetchNearby,
       _lastKnownProvider = lastKnownProvider ?? _lastKnown;

  final NearbyLocationProvider _locationProvider;
  final NearbyLocationReporter _reporter;
  final NearbyFetcher _fetch;
  final NearbyLocationProvider _lastKnownProvider;

  final RxList<NearbyUser> users = <NearbyUser>[].obs;
  final RxBool isLoading = false.obs;
  final RxInt currentPage = 1.obs;
  final RxBool hasMore = true.obs;

  /// 首屏加载失败（列表为空且请求失败）：驱动失败态+重试（设计系统 §2.11）
  final RxBool loadFailed = false.obs;

  /// 正在定位
  final RxBool locating = false.obs;

  /// 定位彻底失败（含上次已知位置兜底也无）：驱动「无法获取定位」空态
  final RxBool noLocation = false.obs;

  /// 当前经纬度（null = 未取到）
  NearbyCoords? coords;

  /// 性别筛选 chip（照稿 nearbyG：全部/男/女）
  final RxString genderTab = '全部'.obs;

  /// 已打招呼的用户 id（照稿「已打招呼」disabled 态，本地状态）
  final RxSet<String> greeted = <String>{}.obs;

  /// 距离档位 chip（1/5/10/50km，默认 10km，切换即重查）
  final RxDouble distance = nearbyDefaultDistance.obs;

  /// 收到的未处理招呼数（AppBar 红点；服务端无推送，进页轮询一次作为提示）
  final RxInt unhandledGreetings = 0.obs;

  /// 当前筛选下的展示列表
  List<NearbyUser> get displayUsers => filterByGender(users, genderTab.value);

  /// 统计 records 中未处理（status==0）的招呼数（纯函数，供单测）
  static int countUnhandled(List<dynamic>? records) {
    if (records == null) return 0;
    return records
        .where((r) => r is Map<String, dynamic> && (r['status'] ?? 0) == 0)
        .length;
  }

  /// 拉取收到的招呼（第一页），更新未处理数 → AppBar 红点。
  /// 静默失败：接口异常不打断附近列表（红点保持 0）。
  Future<void> loadUnhandledGreetingCount() async {
    try {
      final result = await SocialService().getReceivedGreetings(page: 1);
      if (result.success && result.data != null) {
        unhandledGreetings(countUnhandled(result.data!['records'] as List?));
      }
    } catch (_) {
      // 静默
    }
  }

  void switchGenderTab(String value) {
    genderTab(value);
  }

  /// 切换距离档位：重置分页重查（坐标已缓存，不重新定位）
  Future<void> switchDistance(double value) async {
    if (distance.value == value) return;
    distance(value);
    _beginNewGeneration(); // PP-084：作废在途的旧档位请求
    currentPage(1);
    hasMore(true);
    users.clear();
    await loadUsers();
  }

  /// 打招呼（接已有 greeting 接口，默认第一条预设语）：
  /// 成功置 greeted（按钮变「已打招呼」disabled）；返回是否成功。
  Future<bool> greet(NearbyUser user, String content) async {
    if (greeted.contains(user.userId)) return false;
    try {
      final result = await SocialService().sendGreeting(
        SendGreetingRequest(toUserId: user.userId, content: content),
      );
      if (result.success) {
        greeted.add(user.userId);
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  void onInit() {
    super.onInit();
    start();
    // 未处理招呼数不阻塞附近列表加载（服务端无推送，作为 AppBar 红点提示）
    loadUnhandledGreetingCount();
  }

  /// 定位 + 上报 + 首屏查询（进页 / 空态「开启定位」/ 重试入口）
  Future<void> start() async {
    await _ensureLocation();
    await loadUsers();
  }

  /// 取定位（有坐标则跳过）；实时定位失败回退上次已知位置（并 toast 提示），
  /// 两者都无则置 noLocation 交给「无法获取定位」空态引导。拉列表前必先上报自己。
  Future<void> _ensureLocation() async {
    if (coords != null) return;
    locating(true);
    noLocation(false);
    try {
      var c = await _locationProvider();
      var fromLastKnown = false;
      if (c == null) {
        // 实时定位失败（权限拒绝/MIUI AppOp）→ 上次已知位置兜底
        c = await _lastKnownProvider();
        fromLastKnown = c != null;
      }
      if (c != null) {
        coords = c;
        if (fromLastKnown) {
          // 纯 Dart 单测无 WidgetsBinding 时 OkToast 内部会抛，单独吞掉，
          // 不能影响后续上报/查询
          try {
            OkToast.showToast('定位失败，正在使用上次的位置'.tr);
          } catch (_) {}
        }
        // 上报失败不阻塞查询（GEO 未激活最多查不到自己，不影响别人发现自己）
        await _reporter(c.lng, c.lat);
      } else {
        noLocation(true);
      }
    } catch (_) {
      // 定位异常视为未取到
      noLocation(true);
    } finally {
      locating(false);
    }
  }

  /// 空页最多连续跳过几页（PP-012）。
  ///
  /// 服务端 Redis GEO 分支是「先按页截取、后过滤 24h 活跃」
  /// （DiscoveryServiceImpl `removeIf` 在 `subList` 之后），**中间页可能是空数组**；
  /// 空页 ≠ 到底。但也不能无限翻，给一个上界。
  static const int kMaxEmptyPageSkips = 3;

  /// 查询代次（PP-084）：切档 / 下拉刷新等**重置式查询**自增一代，
  /// 在途的旧代次请求据此作废——否则会出现「chip 是 5km、列表是 10km」。
  int _generation = 0;

  /// 当前正在跑的请求属于哪一代（-1 = 无）。
  int _loadingGeneration = -1;

  /// 作废在途请求、开启新一代（切档/刷新前调用）。
  void _beginNewGeneration() => _generation++;

  Future<void> loadUsers() async {
    final generation = _generation;
    // 只有**同一代次内**的重复调用才拦截（触底会重复触发，去重仍必需）；
    // 刚重置过的新代次必须放行，否则新筛选一个请求都发不出去。
    if (isLoading.value && _loadingGeneration == generation) return;
    if (!hasMore.value) return;
    _loadingGeneration = generation;
    isLoading(true);
    loadFailed(false);
    try {
      var page = currentPage.value;
      var emptyStreak = 0;

      while (true) {
        final result = await _fetch(
          longitude: coords?.lng,
          latitude: coords?.lat,
          distance: distance.value,
          page: page,
        );

        // 代次已过期：这批结果属于旧的档位/坐标，丢弃（也不能再碰分页游标）
        if (generation != _generation) return;

        if (!result.success || result.data == null) {
          if (users.isEmpty) loadFailed(true);
          return;
        }

        if (result.data!.isNotEmpty) {
          users.addAll(result.data!);
          currentPage(page + 1);
          // 有数据就说明还没到底（即便之前跳过过空洞）
          hasMore(true);
          return;
        }

        // 空页：可能是被 24h 活跃过滤挖空，继续往后翻而不是判定结束
        emptyStreak++;
        if (shouldKeepPagingAfterEmptyPage(emptyStreak, kMaxEmptyPageSkips)) {
          page++;
          continue;
        }
        hasMore(false);
        return;
      }
    } catch (e) {
      if (generation != _generation) return;
      if (users.isEmpty) loadFailed(true);
    } finally {
      // 过期请求不得关掉新一代的 loading
      if (generation == _generation) isLoading(false);
    }
  }

  /// 下拉刷新：重新定位 + 重新查询
  @override
  Future<void> refresh() async {
    _beginNewGeneration(); // PP-084：作废在途请求（旧坐标/旧档位）
    currentPage(1);
    hasMore(true);
    users.clear();
    coords = null;
    noLocation(false);
    await _ensureLocation();
    await loadUsers();
  }

  /// 空态引导开启定位：请求系统定位权限（permission_handler）。
  Future<void> openLocation() async {
    try {
      final status = await Permission.locationWhenInUse.request();
      if (status.isGranted) {
        _toast('定位已开启'.tr, '马上为你刷新附近的人'.tr);
        await refresh();
      } else if (status.isPermanentlyDenied) {
        _toast('定位未开启'.tr, '请在系统设置中允许定位后重试'.tr);
      } else {
        _toast('定位未开启'.tr, '允许定位后，才能看到附近的人'.tr);
      }
    } catch (_) {
      _toast('提示'.tr, '定位服务暂不可用，请稍后再试'.tr);
    }
  }

  void _toast(String title, String message) {
    Get.snackbar(
      title,
      message,
      backgroundColor: OkColors.toastBg,
      colorText: OkColors.textInverse,
      borderRadius: OkRadius.r12,
      snackPosition: SnackPosition.BOTTOM,
      margin: const EdgeInsets.all(OkSpacing.s16),
      duration: const Duration(seconds: 2),
    );
  }

  // ==== 默认实现（真机/模拟器） ====

  static Future<NearbyCoords?> _locate() async {
    final c = await LocationReportService.instance.locate(
      requestPermission: true,
    );
    return c == null ? null : (lng: c.lng, lat: c.lat);
  }

  static Future<NearbyCoords?> _lastKnown() async {
    final c = await LocationReportService.instance.lastKnown();
    return c == null ? null : (lng: c.lng, lat: c.lat);
  }

  static Future<bool> _report(double lng, double lat) =>
      LocationReportService.instance.report(lng, lat);

  static Future<ApiResponse<List<NearbyUser>>> _fetchNearby({
    double? longitude,
    double? latitude,
    double distance = nearbyDefaultDistance,
    int page = 1,
  }) {
    return SocialService().getNearbyUsers(
      longitude: longitude,
      latitude: latitude,
      distance: distance,
      page: page,
    );
  }
}
