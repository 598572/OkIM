import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 我的状态（照稿 s-me .st-pill + openStatusPicker：六状态彩点胶囊）。
/// user-status-sync：服务端持久化，SP 缓存仅作缓存（先显后同步）——
/// 参照 moments_cover.dart 范式：load 先读本地缓存立即生效，再异步拉
/// GET profile/me 覆盖（重装/换机恢复）；setStatus 乐观写本地 + PUT
/// {userStatus} 失败回滚 previous，成功才保留。
/// 状态枚举 0=在线/1=忙碌/2=睡觉/3=追剧中/4=学习中/5=离线（与照稿顺序一致）。

/// 六状态（照稿 openStatusPicker 顺序，下标即服务端枚举值）。
/// getter 而非 const/final：每次访问重新 .tr，语言热切换即时生效；
/// 比较派发两端（picker 传入值 / 列表自身）同源同走 .tr。
List<String> get kUserStatusTexts => [
      '在线'.tr,
      '忙碌'.tr,
      '睡觉'.tr,
      '追剧中'.tr,
      '学习中'.tr,
      '离线'.tr,
    ];

/// 纯函数：状态文本 → 服务端枚举 int（0-5）。未知值兜底 0（在线）。
int statusToInt(String status) {
  final i = kUserStatusTexts.indexOf(status);
  return i < 0 ? 0 : i;
}

/// 纯函数：服务端枚举 int → 状态文本。null/越界/负数兜底「在线」。
String statusFromInt(int? v) {
  if (v == null || v < 0 || v >= kUserStatusTexts.length) {
    return kUserStatusTexts[0];
  }
  return kUserStatusTexts[v];
}

/// 服务端字段读写注入签名（单测替换网络 IO，与 MomentsCoverStore 注入风格一致）
typedef ProfileMapFn = Future<Map<String, dynamic>?> Function();
typedef ProfileUpdateFn = Future<bool> Function(Map<String, dynamic> body);

/// 我的状态存取：本地缓存 + 服务端持久化。
/// 供 mine 页胶囊与测试注入（Get.put 后 Get.find）。
class MeStatusStore extends GetxService {
  MeStatusStore({
    ProfileMapFn? fetchProfileImpl,
    ProfileUpdateFn? updateProfileImpl,
  })  : _fetchProfileImpl = fetchProfileImpl ?? _defaultFetchProfile,
        _updateProfileImpl = updateProfileImpl ?? _defaultUpdateProfile;

  final ProfileMapFn _fetchProfileImpl;
  final ProfileUpdateFn _updateProfileImpl;

  static const String prefsKey = 'okim_status';

  /// 默认状态（ getter：随语言取「在线」翻译文案，与 statuses 同源）
  static String get defaultStatus => '在线'.tr;

  /// 六状态（照稿 openStatusPicker 顺序）
  static List<String> get statuses => kUserStatusTexts;

  /// 状态彩点颜色（照稿 STATUS_STYLE：在线绿 / 忙碌红 / 睡觉靛 / 追剧紫 / 学习金 / 离线灰）。
  /// 入参来自 statuses 列表（同源 .tr 文案），按文案派发改 if/else 两端同加 .tr。
  static Color colorOf(String status) {
    if (status == '在线'.tr) {
      return OkColors.primary;
    }
    if (status == '忙碌'.tr) {
      return OkColors.danger;
    }
    if (status == '睡觉'.tr) {
      return OkColors.indigo;
    }
    if (status == '追剧中'.tr) {
      return OkColors.purple;
    }
    if (status == '学习中'.tr) {
      return OkColors.gold;
    }
    if (status == '离线'.tr) {
      return OkColors.textTertiary;
    }
    return OkColors.primary;
  }

  /// 校验状态合法性（非法值回退默认「在线」）
  static String sanitize(String? status) {
    if (status == null || !statuses.contains(status)) return defaultStatus;
    return status;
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

  /// 当前状态（Rx：mine 页胶囊 Obx 自动刷新）
  final RxString status = defaultStatus.obs;

  SharedPreferences? _prefs;

  /// 纯函数：服务端 profile → 状态文本（null/越界兜底「在线」，供单测钉语义）
  static String statusFromProfile(Map<String, dynamic>? profile) {
    return statusFromInt(profile?['userStatus'] as int?);
  }

  /// 启动时加载：先读本地缓存立即生效，再异步拉服务端覆盖（重装/换机恢复）。
  /// 测试环境无插件/无网络时静默降级（保留缓存/默认在线）。
  Future<void> load() async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      status.value = sanitize(prefs.getString(prefsKey));
    } catch (_) {
      // SharedPreferences 不可用（widget test 未 mock 等）：本地闭环降级
    }
    try {
      // null = 网络不可达/未登录（未知态，保留缓存）；Map = 服务端权威值
      final profile = await _fetchProfileImpl();
      if (profile != null) {
        final remote = statusFromProfile(profile);
        if (remote != status.value) {
          status.value = remote;
          await _cache(remote);
        }
      }
    } catch (_) {
      // 网络异常静默：保留缓存，下次进页再同步
    }
  }

  /// 保存状态（乐观写本地 + PUT {userStatus} 失败回滚 previous）。
  /// 返回服务端是否确认成功（失败时 UI/缓存已回滚旧值）。
  Future<bool> setStatus(String s) async {
    final next = sanitize(s);
    final previous = status.value;
    status.value = next;
    await _cache(next);
    try {
      final ok = await _updateProfileImpl({'userStatus': statusToInt(next)});
      if (!ok) {
        status.value = previous;
        await _cache(previous);
      }
      return ok;
    } catch (_) {
      status.value = previous;
      await _cache(previous);
      return false;
    }
  }

  Future<void> _cache(String s) async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      await prefs.setString(prefsKey, s);
    } catch (_) {}
  }
}
