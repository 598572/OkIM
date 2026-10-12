import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'media_download_type.dart';

/// 媒体磁盘缓存管理
class MediaCacheManager {
  static final MediaCacheManager _instance = MediaCacheManager._();
  factory MediaCacheManager() => _instance;
  MediaCacheManager._();

  static const int _maxCacheBytes = 200 * 1024 * 1024; // 200MB
  static const double _evictTarget = 0.8; // 淘汰到 80%

  Directory? _thumbnailsDir;
  Directory? _voiceDir;
  Directory? _videoDir;

  /// 已缓存的文件 hash set（URL hash → 文件路径）
  final Set<String> _cachedHashes = {};

  bool _initialized = false;

  /// 初始化缓存目录，扫描已有文件
  Future<void> initialize() async {
    if (_initialized) return;

    final appDir = await getApplicationSupportDirectory();
    final cacheRoot = Directory(p.join(appDir.path, 'media_cache'));
    _thumbnailsDir = Directory(p.join(cacheRoot.path, 'thumbnails'));
    _voiceDir = Directory(p.join(cacheRoot.path, 'voice'));
    _videoDir = Directory(p.join(cacheRoot.path, 'video'));

    if (!_thumbnailsDir!.existsSync()) {
      _thumbnailsDir!.createSync(recursive: true);
    }
    if (!_voiceDir!.existsSync()) {
      _voiceDir!.createSync(recursive: true);
    }
    if (!_videoDir!.existsSync()) {
      _videoDir!.createSync(recursive: true);
    }

    // 扫描已有文件填充内存缓存
    _scanExistingFiles(_thumbnailsDir!);
    _scanExistingFiles(_voiceDir!);
    _scanExistingFiles(_videoDir!);

    _initialized = true;
  }

  void _scanExistingFiles(Directory dir) {
    if (!dir.existsSync()) return;
    for (final file in dir.listSync().whereType<File>()) {
      _cachedHashes.add(p.basenameWithoutExtension(file.path));
    }
  }

  /// 获取本地缓存文件，不存在返回 null
  File? getCachedFile(String url) {
    final hash = _urlHash(url);
    if (!_cachedHashes.contains(hash)) return null;

    final ext = _urlExtension(url);
    for (final dir in [_thumbnailsDir, _voiceDir, _videoDir]) {
      if (dir == null) continue;
      final file = File(p.join(dir.path, '$hash$ext'));
      if (file.existsSync()) return file;
    }
    return null;
  }

  /// 创建空文件并返回引用（用于流式写入，如视频缓存）
  Future<File> createTempFile(String url, MediaDownloadType type) async {
    final hash = _urlHash(url);
    final ext = _urlExtension(url);
    final dir = switch (type) {
      MediaDownloadType.voice => _voiceDir!,
      MediaDownloadType.video => _videoDir!,
      _ => _thumbnailsDir!,
    };
    return File(p.join(dir.path, '$hash$ext'));
  }

  /// 注册文件已缓存（流式写入后调用，更新内存缓存 set）
  void registerCached(String url) {
    _cachedHashes.add(_urlHash(url));
  }

  /// 保存文件到磁盘
  Future<File> saveFile(String url, List<int> bytes, MediaDownloadType type) async {
    final hash = _urlHash(url);
    final ext = _urlExtension(url);
    final dir = switch (type) {
      MediaDownloadType.voice => _voiceDir!,
      MediaDownloadType.video => _videoDir!,
      _ => _thumbnailsDir!,
    };
    final file = File(p.join(dir.path, '$hash$ext'));

    await file.writeAsBytes(bytes);
    _cachedHashes.add(hash);

    // 异步检查缓存大小，不阻塞当前操作
    _evictIfNeeded();

    return file;
  }

  /// 检查 URL 是否已缓存
  bool isCached(String url) => _cachedHashes.contains(_urlHash(url));

  /// 标记已缓存（外部已验证文件存在时调用）
  void markAsCached(String url) => _cachedHashes.add(_urlHash(url));

  /// 清空所有缓存
  Future<void> clearAll() async {
    if (_thumbnailsDir?.existsSync() ?? false) {
      await _thumbnailsDir!.delete(recursive: true);
      _thumbnailsDir!.createSync(recursive: true);
    }
    if (_voiceDir?.existsSync() ?? false) {
      await _voiceDir!.delete(recursive: true);
      _voiceDir!.createSync(recursive: true);
    }
    if (_videoDir?.existsSync() ?? false) {
      await _videoDir!.delete(recursive: true);
      _videoDir!.createSync(recursive: true);
    }
    _cachedHashes.clear();
  }

  /// 获取缓存总大小（字节）
  Future<int> getCacheSize() async {
    int size = 0;
    for (final dir in [_thumbnailsDir, _voiceDir, _videoDir]) {
      if (dir == null || !dir.existsSync()) continue;
      for (final file in dir.listSync().whereType<File>()) {
        size += await file.length();
      }
    }
    return size;
  }

  /// LRU 淘汰：超过上限时删除最旧文件
  Future<void> _evictIfNeeded() async {
    try {
      final totalSize = await getCacheSize();
      if (totalSize <= _maxCacheBytes) return;

      final targetSize = (_maxCacheBytes * _evictTarget).floor();

      // 收集所有文件并按修改时间排序
      final files = <File>[];
      for (final dir in [_thumbnailsDir, _voiceDir, _videoDir]) {
        if (dir == null || !dir.existsSync()) continue;
        files.addAll(dir.listSync().whereType<File>());
      }
      files.sort((a, b) {
        final aTime = a.lastAccessedSync().millisecondsSinceEpoch;
        final bTime = b.lastAccessedSync().millisecondsSinceEpoch;
        return aTime.compareTo(bTime);
      });

      var currentSize = totalSize;
      for (final file in files) {
        if (currentSize <= targetSize) break;
        final len = await file.length();
        _cachedHashes.remove(p.basenameWithoutExtension(file.path));
        await file.delete();
        currentSize -= len;
      }
    } catch (_) {
      // 淘汰失败不影响主流程
    }
  }

  /// URL → 文件名 hash（SHA-256 前 16 位 hex）
  String _urlHash(String url) {
    final bytes = utf8.encode(url);
    var digest = Uint8List(32);
    // 简单哈希：用字符串的位运算代替 dart:crypto 依赖
    for (var i = 0; i < bytes.length; i++) {
      digest[i % 32] = (digest[i % 32] + bytes[i] * (i + 1)) & 0xFF;
    }
    return digest.take(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// 从 URL 提取扩展名
  String _urlExtension(String url) {
    try {
      // 去掉 query 参数
      final path = Uri.parse(url).path;
      final ext = p.extension(path).toLowerCase();
      if ({'.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp'}.contains(ext)) {
        return ext;
      }
      if ({'.m4a', '.aac', '.mp3', '.wav', '.ogg'}.contains(ext)) {
        return ext;
      }
      if ({'.mp4', '.mov', '.m4v', '.mkv', '.avi', '.webm'}.contains(ext)) {
        return ext;
      }
    } catch (_) {}
    // 默认扩展名
    return '.bin';
  }
}
