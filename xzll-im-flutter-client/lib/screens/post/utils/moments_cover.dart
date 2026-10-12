import 'dart:convert';

import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/config/api_config.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';

/// 朋友圈封面背景（走查 7 轮：服务端持久化，重装/换机不丢）。
/// 自定义封面 = 上传后的图片相对 URL，存 im_user.moments_cover_url；
/// SharedPreferences 仅作缓存（先显后同步）。显示时经 [coverSource] 决策。

/// SharedPreferences 缓存键（未登录/未知账号时的兜底键，PP-090 前的老键）
const String kMomentsCoverUrlKey = 'moments_cover_url';

/// 封面缓存的**账号维度** key（PP-090，纯函数便于钉测）。
///
/// 原先固定用 [kMomentsCoverUrlKey]：A 登出、B 同机登录后，B 进朋友圈会读到 A 的
/// 封面缓存 —— `load()` 是「先显缓存、再拉服务端」，而登出路径
/// （`settings_page`）只清内存态、不动 SharedPreferences
/// （`AuthTools.clearAuthState` 只在启动校验失败 / 401 时跑），所以没人清得掉。
/// 按账号隔离 key 后，B 命中不到 A 的缓存，切回 A 时又能秒显自己的封面。
/// 同族问题：PP-028 个性签名（`okim_my_sign`）、`okim_status`。
String momentsCoverPrefsKey(String userId) =>
    userId.isEmpty ? kMomentsCoverUrlKey : '${kMomentsCoverUrlKey}_$userId';

/// 纯函数：存储的封面 URL → 可显示源。
/// - 空白/null → null（调用方走默认品牌渐变）
/// - 非空 → 经 [ApiConstants.getFullAvatarUrl] 拼白名单完整 URL
///   （已是完整 http(s) URL 时原样返回，见其内部防御）
String? coverSource(String? stored) {
  final s = stored?.trim();
  if (s == null || s.isEmpty) return null;
  return ApiConstants.getFullAvatarUrl(s);
}

/// 服务端字段读写注入签名（单测替换网络 IO，与 GreetingController 注入风格一致）
typedef ProfileMapFn = Future<Map<String, dynamic>?> Function();
typedef ProfileUpdateFn = Future<bool> Function(Map<String, dynamic> body);
/// 当前登录用户 id（PP-090：缓存按账号隔离；单测注入切换账号）
typedef UserIdFn = String Function();

/// 封面存取：本地缓存 + 服务端持久化。
/// 供 banner 与测试注入（Get.put 后 Get.find）。
class MomentsCoverStore extends GetxService {
  MomentsCoverStore({
    ProfileMapFn? fetchProfileImpl,
    ProfileUpdateFn? updateProfileImpl,
    UserIdFn? userIdProvider,
  })  : _fetchProfileImpl = fetchProfileImpl ?? _defaultFetchProfile,
        _updateProfileImpl = updateProfileImpl ?? _defaultUpdateProfile,
        _userId = userIdProvider ?? _defaultUserId;

  final ProfileMapFn _fetchProfileImpl;
  final ProfileUpdateFn _updateProfileImpl;
  final UserIdFn _userId;

  /// 当前登录用户 id（PP-090：缓存按账号隔离的依据）
  static String _defaultUserId() {
    if (Get.isRegistered<AppData>()) {
      final id = Get.find<AppData>().user.value.id;
      if (id.isNotEmpty) return id;
    }
    return ApiConfig.currentUserId ?? '';
  }

  static Future<Map<String, dynamic>?> _defaultFetchProfile() async {
    if (!Get.isRegistered<AppData>()) return null;
    final appData = Get.find<AppData>();
    final resp = await http.get(
      Uri.parse(ApiConstants.getUserProfile),
      headers: appData.getAuthHeaders(),
    );
    if (resp.statusCode != 200) return null;
    final parsed = json.decode(resp.body);
    if (parsed is Map && parsed['code'] == 1 && parsed['data'] is Map) {
      return Map<String, dynamic>.from(parsed['data'] as Map);
    }
    return null;
  }

  static Future<bool> _defaultUpdateProfile(Map<String, dynamic> body) async {
    if (!Get.isRegistered<AppData>()) return false;
    final appData = Get.find<AppData>();
    final resp = await http.put(
      Uri.parse(ApiConstants.updateUserProfile),
      headers: {
        ...appData.getAuthHeaders(),
        'Content-Type': 'application/json',
      },
      body: json.encode(body),
    );
    if (resp.statusCode != 200) return false;
    final parsed = json.decode(resp.body);
    return parsed is Map && parsed['code'] == 1;
  }

  /// 当前封面（相对 URL；空串 = 未自定义）
  final RxString cover = ''.obs;

  SharedPreferences? _prefs;

  /// 纯函数：服务端 profile → 封面 URL（null/空串规整为 ''，供单测钉语义）
  static String coverFromProfile(Map<String, dynamic>? profile) {
    final v = profile?['momentsCoverUrl'];
    if (v == null) return '';
    return v.toString().trim();
  }

  /// 已为哪个账号加载过（PP-090：账号切换后必须按新账号重来）
  String? _loadedUserId;

  /// 启动时加载：先读本地缓存立即生效，再异步拉服务端覆盖（重装/换机恢复）。
  /// 测试环境无插件/无网络时静默降级（保留缓存/默认渐变）。
  ///
  /// PP-090：同一账号重复调用直接返回（banner 每次挂载都会调，
  /// 保持原来「一次/账号」的请求量）；账号变了则整体重来——
  /// `cover` 是跨登出存活的内存态，不清就会把上一个账号的封面留给下一个人。
  Future<void> load() async {
    final userId = _userId();
    if (_loadedUserId == userId) return;
    _loadedUserId = userId;
    cover.value = '';
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      cover.value = prefs.getString(momentsCoverPrefsKey(userId)) ?? '';
    } catch (_) {
      // SharedPreferences 不可用（widget test 未 mock 等）：本地闭环降级
    }
    try {
      // null = 网络不可达/未登录（未知态，保留缓存）；Map = 服务端权威值
      final profile = await _fetchProfileImpl();
      if (profile != null) {
        final remote = coverFromProfile(profile);
        // 服务端有值 → 覆盖本地；服务端明确为空 → 清本地（多端一致）
        if (remote != cover.value) {
          cover.value = remote;
          await _cache(remote);
        }
      }
    } catch (_) {
      // 网络异常静默：保留缓存，下次进页再同步
    }
  }

  /// 保存封面 URL（相对）。乐观写本地缓存 + PUT 服务端；失败回滚。
  Future<bool> setCover(String url) async {
    final previous = cover.value;
    cover.value = url;
    await _cache(url);
    try {
      final ok = await _updateProfileImpl({'momentsCoverUrl': url});
      if (!ok) {
        cover.value = previous;
        await _cache(previous);
      }
      return ok;
    } catch (_) {
      cover.value = previous;
      await _cache(previous);
      return false;
    }
  }

  /// 清除自定义封面（回到默认渐变）：本地清 + 服务端清（空串语义）
  Future<void> clear() async {
    cover.value = '';
    await _cache('');
    try {
      await _updateProfileImpl({'momentsCoverUrl': ''});
    } catch (_) {
      // 服务端清失败静默：本地已清，下次 setCover 会再同步
    }
  }

  Future<void> _cache(String url) async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      // PP-090：只写当前账号那一份缓存
      final key = momentsCoverPrefsKey(_userId());
      if (url.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, url);
      }
    } catch (_) {}
  }
}
