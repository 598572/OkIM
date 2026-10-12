import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:gal/gal.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// CH7W-064：图片/视频保存到系统相册（替代 CH7W-061 摘除的假成功按钮）。
///
/// 真机实锤的坑（K70）：查看器 localPaths 给的是缩略图缓存
/// （media_cache/thumbnails/*.bin，无扩展名低清）——gal 靠扩展名定 MIME，
/// 直接 putImage 报 GalException/UNEXPECTED，且存的也只是缩略图。
/// 因此：缩略图/无扩展名的本地路径一律不作保存源，统一走原图 URL 下载。
/// 图片用 putImageBytes（不依赖扩展名）；视频拷临时文件加扩展名后 putVideo。
class SaveMediaService {
  SaveMediaService._();

  /// 测试缝：URL→本地文件 的解析器（默认走 HTTP 缓存）。widget test 里
  /// 注入同步抛错/临时文件，避免真实网络与重试定时器。
  @visibleForTesting
  static Future<File?> Function(String url)? fileResolverOverride;

  /// 可直存相册的媒体扩展名（gal 依此定 MIME；.bin 等缓存后缀排除）
  static const _mediaExts = {
    '.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp', '.heic',
    '.mp4', '.mov', '.avi', '.mkv',
  };

  /// 本地路径可否作保存源：存在 + 媒体扩展名 + 非缩略图缓存
  static bool _isUsableLocal(String? localPath) {
    if (localPath == null || localPath.isEmpty) return false;
    if (localPath.contains('/thumbnails/')) return false; // 缩略图低清
    if (!_mediaExts.contains(p.extension(localPath).toLowerCase())) {
      return false;
    }
    return File(localPath).existsSync();
  }

  static Future<File> _resolveFile(String url, String? localPath) async {
    if (_isUsableLocal(localPath)) return File(localPath!);
    if (fileResolverOverride != null) {
      final f = await fileResolverOverride!(url);
      if (f == null) throw Exception('未取到媒体文件');
      return f;
    }
    return DefaultCacheManager().getSingleFile(url);
  }

  /// 无扩展名的缓存文件拷到临时目录并补扩展名（gal 需要）
  static File _withExtension(File src, String url, String defaultExt) {
    if (p.extension(src.path).isNotEmpty) return src;
    final ext = p.extension(url).isNotEmpty ? p.extension(url) : defaultExt;
    final dst = File(
        '${Directory.systemTemp.path}/okim_save_${DateTime.now().millisecondsSinceEpoch}$ext');
    dst.writeAsBytesSync(src.readAsBytesSync());
    return dst;
  }

  static Future<void> saveImage(String url, {String? localPath}) async {
    try {
      final file = await _resolveFile(url, localPath);
      info('💾 保存图片: localUsable=${_isUsableLocal(localPath)}, path=${file.path}',
          tag: 'save_media');
      // putImageBytes 不依赖扩展名（MediaStore image/* MIME），对缓存
      // 无扩展名文件最稳
      await Gal.putImageBytes(await file.readAsBytes(),
          album: 'OkIM', name: 'okim_${DateTime.now().millisecondsSinceEpoch}');
      info('✅ 保存图片成功', tag: 'save_media');
      OkToast.showToast('已保存到相册'.tr, showIcon: false);
    } catch (e, s) {
      error('❌ 保存图片失败: $e\n$s');
      OkToast.showToast('保存失败，请重试'.tr, showIcon: false);
    }
  }

  /// 视频保存（微信语义）；putVideo 只有 path 版，无扩展名缓存需拷贝补 .mp4
  static Future<void> saveVideo(String url) async {
    try {
      final file = await _resolveFile(url, null);
      final src = _withExtension(file, url, '.mp4');
      info('💾 保存视频: path=${src.path}', tag: 'save_media');
      await Gal.putVideo(src.path, album: 'OkIM');
      info('✅ 保存视频成功', tag: 'save_media');
      OkToast.showToast('已保存到相册'.tr, showIcon: false);
    } catch (e, s) {
      error('❌ 保存视频失败: $e\n$s');
      OkToast.showToast('保存失败，请重试'.tr, showIcon: false);
    }
  }
}
