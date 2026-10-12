import 'dart:io';

import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';

/// SEC-13: 登出本地敏感数据清理器（CWE-212 残留）。
/// 清理范围：用户数据 DB（客户端消息/资料库、SDK 消息库、好友缓存库）；
/// 认证凭据 SP 键由 AppData.clearLocalAuthState()（AuthTools.clearAuthState）定向清理；
/// 非敏感用户偏好（设置类 SP 键）保留不删。
class LocalDataCleaner {
  LocalDataCleaner._();

  /// SEC-13: 用户数据 DB 文件名清单（纯函数，单测锚点）。
  /// [userId] 为空时不产生任何用户库文件名（防误删共享库）。
  static List<String> userDataDbFileNames(String userId) {
    if (userId.isEmpty) {
      return const [];
    }
    return [
      'xzll_$userId.db', // 客户端消息/会话/用户资料库（含 phone/email）
      'xzll_im_sdk_$userId.db', // SDK 消息库
      'user_cache.db', // 好友缓存库
    ];
  }

  /// 登出清理：删除用户数据 DB 文件 + 清理内存认证态。
  /// 调用方负责先完成服务端登出请求。
  static Future<void> clearUserData(String userId) async {
    // 内存认证态（Rx + ApiConfig + web cookie）
    try {
      final AppData appData = Get.find<AppData>();
      appData.clearAuthState();
    } catch (_) {
      // AppData 未注册（如测试环境）跳过内存清理
    }

    // 用户数据 DB 文件逐个删除（不存在则跳过）
    final databasesPath = await getDatabasesPath();
    for (final name in userDataDbFileNames(userId)) {
      final path = p.join(databasesPath, name);
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // 单个文件失败不阻断其余清理（journal/wal 残留由系统下次打开覆盖）
      }
    }
  }

  /// SEC-13: 兼容 sqflite 工厂删除（供已打开连接场景优先走官方 API）。
  static Future<void> deleteDatabaseFile(String path) async {
    await databaseFactory.deleteDatabase(path);
  }
}
