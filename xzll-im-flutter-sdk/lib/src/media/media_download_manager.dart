import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:http/http.dart' as http;

import '../database/xzll_database_manager.dart';
import '../models/xzll_im_message.dart';
import '../utils/logger.dart';
import 'media_cache_manager.dart';
import 'media_download_task.dart';
import 'media_download_type.dart';

/// 媒体下载编排器
///
/// 收到消息后自动下载缩略图和语音文件到本地磁盘，
/// 更新 content JSON 增加本地路径字段。
class MediaDownloadManager {
  static final MediaDownloadManager _instance = MediaDownloadManager._();
  factory MediaDownloadManager() => _instance;
  MediaDownloadManager._();

  final MediaCacheManager _cacheManager = MediaCacheManager();
  final XZLLDatabaseManager _dbManager = XZLLDatabaseManager();

  /// 下载完成通知流：广播 (msgId, chatId) 供 UI 层监听刷新
  final StreamController<MapEntry<String, String>> _onDownloadComplete =
      StreamController<MapEntry<String, String>>.broadcast();

  /// 监听下载完成事件，参数为 MapEntry(msgId, chatId)
  Stream<MapEntry<String, String>> get onDownloadComplete => _onDownloadComplete.stream;

  /// 下载队列
  final List<MediaDownloadTask> _queue = [];

  /// 正在活跃下载的 URL set（去重）
  final Set<String> _activeUrls = {};

  /// 最大并发下载数
  static const int _maxConcurrent = 3;

  /// 当前活跃下载数
  int _activeCount = 0;

  bool _initialized = false;

  /// 初始化（在 SDK init 时调用）
  Future<void> initialize() async {
    if (_initialized) return;
    await _cacheManager.initialize();
    _initialized = true;
    XZLLLogger.i('MediaDownloadManager 初始化完成');
  }

  /// 根据消息内容决定是否需要下载，并加入队列
  void enqueueForMessage(XZLLIMMessage message) {
    if (!_initialized) return;

    final type = message.type;
    final content = message.content;
    final msgId = message.msgId;
    final chatId = message.chatId;

    if (msgId.isEmpty || chatId.isEmpty || content.isEmpty) return;

    String? downloadUrl;
    MediaDownloadType? downloadType;
    String contentFieldKey = 'localThumbnailPath';

    if (type == 4) {
      // 图片：下载 thumbnailUrl
      downloadUrl = _extractThumbnailUrl(content);
      downloadType = MediaDownloadType.thumbnail;
    } else if (type == 5) {
      // 视频：下载封面
      downloadUrl = _extractVideoCoverUrl(content);
      downloadType = MediaDownloadType.thumbnail;
    } else if (type == 2) {
      // 语音：下载完整文件
      downloadUrl = _extractVoiceUrl(content);
      downloadType = MediaDownloadType.voice;
      contentFieldKey = 'localVoicePath';
    }

    if (downloadUrl == null || downloadType == null) return;

    // 检查 content JSON 中是否已有本地路径且文件存在
    if (_alreadyHasLocalPath(content, contentFieldKey)) return;

    // 检查是否已缓存
    if (_cacheManager.isCached(downloadUrl)) {
      final cachedFile = _cacheManager.getCachedFile(downloadUrl);
      if (cachedFile != null && cachedFile.existsSync()) {
        _updateContentWithLocalPath(msgId, chatId, content, contentFieldKey, cachedFile.path);
        return;
      }
    }

    // 检查是否已在队列或正在下载
    if (_activeUrls.contains(downloadUrl)) return;
    if (_queue.any((t) => t.url == downloadUrl)) return;

    _queue.add(MediaDownloadTask(
      msgId: msgId,
      chatId: chatId,
      url: downloadUrl,
      type: downloadType,
      contentFieldKey: contentFieldKey,
    ));

    _processQueue();
  }

  /// 清空缓存
  Future<void> clearCache() async {
    _queue.clear();
    _activeUrls.clear();
    await _cacheManager.clearAll();
  }

  /// 通知 UI 刷新指定消息
  void _notifyComplete(String msgId, String chatId) {
    if (!_onDownloadComplete.isClosed) {
      _onDownloadComplete.add(MapEntry(msgId, chatId));
    }
  }

  /// 释放资源
  void dispose() {
    _onDownloadComplete.close();
  }

  /// 检查视频是否已缓存到本地，返回本地路径或 null
  String? getLocalVideoPath(String videoUrl) {
    final file = _cacheManager.getCachedFile(videoUrl);
    if (file != null && file.existsSync()) return file.path;
    return null;
  }

  /// 缓存视频文件到本地（播放成功后调用）
  /// 使用流式下载直接写磁盘，避免大文件撑爆内存
  /// 返回本地文件路径，失败返回 null
  Future<String?> cacheVideo(String videoUrl, String msgId, String chatId) async {
    if (!_initialized) return null;
    if (_cacheManager.isCached(videoUrl)) {
      final file = _cacheManager.getCachedFile(videoUrl);
      if (file != null && file.existsSync()) return file.path;
    }

    // 防止重复下载
    if (_activeUrls.contains(videoUrl)) return null;

    final client = http.Client();
    try {
      XZLLLogger.i('开始缓存视频: $videoUrl');
      final request = http.Request('GET', Uri.parse(videoUrl));
      final response = await client.send(request).timeout(
        const Duration(minutes: 10),
      );

      if (response.statusCode == 200) {
        final file = await _cacheManager.createTempFile(videoUrl, MediaDownloadType.video);
        final sink = file.openWrite();
        try {
          await for (final chunk in response.stream) {
            sink.add(chunk);
          }
          await sink.flush();
          await sink.close();

          if (file.existsSync() && file.lengthSync() > 0) {
            _cacheManager.registerCached(videoUrl);
            await _updateContentWithLocalPath(
              msgId, chatId, null, 'localVideoPath', file.path,
              needReadContent: true,
            );
            XZLLLogger.i('视频缓存完成: ${file.path} (${file.lengthSync()} bytes)');
            return file.path;
          } else {
            await file.delete();
          }
        } catch (e) {
          await sink.close();
          if (file.existsSync()) await file.delete();
          XZLLLogger.w('视频缓存写入失败: $e');
        }
      } else {
        XZLLLogger.w('视频缓存下载失败: status=${response.statusCode}');
      }
    } catch (e) {
      XZLLLogger.w('视频缓存异常: $e');
    } finally {
      client.close();
    }
    return null;
  }

  // ==================== 队列处理 ====================

  void _processQueue() {
    while (_activeCount < _maxConcurrent && _queue.isNotEmpty) {
      final task = _queue.removeAt(0);
      _activeUrls.add(task.url);
      _activeCount++;
      _executeDownload(task);
    }
  }

  Future<void> _executeDownload(MediaDownloadTask task) async {
    try {
      final response = await http.get(Uri.parse(task.url)).timeout(
        const Duration(seconds: 30),
      );

      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final file = await _cacheManager.saveFile(
          task.url,
          response.bodyBytes,
          task.type,
        );

        if (file.existsSync() && file.lengthSync() > 0) {
          await _updateContentWithLocalPath(
            task.msgId,
            task.chatId,
            null, // 不传旧 content，让 DB 去读
            task.contentFieldKey,
            file.path,
            // 需要重新从 DB 读取 content
            needReadContent: true,
          );
          XZLLLogger.d('媒体下载完成: ${task.url} -> ${file.path}');
          // 通知 UI 层刷新该消息气泡
          _notifyComplete(task.msgId, task.chatId);
        }
      } else {
        XZLLLogger.w('媒体下载失败: ${task.url}, status=${response.statusCode}');
      }
    } catch (e) {
      XZLLLogger.w('媒体下载异常: ${task.url}, $e');
    } finally {
      _activeUrls.remove(task.url);
      _activeCount--;
      _processQueue();
    }
  }

  // ==================== Content 操作 ====================

  Future<void> _updateContentWithLocalPath(
    String msgId,
    String chatId,
    String? content,
    String fieldKey,
    String localPath, {
    bool needReadContent = false,
  }) async {
    try {
      String contentJson;

      if (needReadContent || content == null) {
        // 从 DB 读取最新 content
        final msg = await _dbManager.getMessageByMsgId(msgId, chatId);
        if (msg == null) return;
        contentJson = msg.content;
      } else {
        contentJson = content;
      }

      final map = _safeParseJson(contentJson);
      if (map == null) return;

      map[fieldKey] = localPath;

      await _dbManager.updateMessageContent(msgId, chatId, jsonEncode(map));
    } catch (e) {
      XZLLLogger.w('更新媒体本地路径失败: $e');
    }
  }

  bool _alreadyHasLocalPath(String content, String fieldKey) {
    final map = _safeParseJson(content);
    if (map == null) return false;
    final localPath = map[fieldKey] as String? ?? '';
    if (localPath.isEmpty) return false;
    return File(localPath).existsSync();
  }

  Map<String, dynamic>? _safeParseJson(String str) {
    try {
      return jsonDecode(str) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ==================== URL 提取 ====================

  String? _extractThumbnailUrl(String content) {
    final map = _safeParseJson(content);
    if (map == null) return null;
    // 只取真正的缩略图URL，不 fallback 到原图（原图太大，浪费带宽）
    return (map['thumbnailUrl'] as String?) ?? (map['thumbnail'] as String?);
  }

  String? _extractVideoCoverUrl(String content) {
    final map = _safeParseJson(content);
    if (map == null) return null;
    return (map['thumbnail'] as String?) ??
        (map['thumbnailUrl'] as String?) ??
        (map['coverUrl'] as String?);
  }

  String? _extractVoiceUrl(String content) {
    final map = _safeParseJson(content);
    if (map == null) return null;
    return (map['url'] as String?) ?? (map['filePath'] as String?);
  }
}
