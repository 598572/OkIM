import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

/// 文件下载/打开工具类
class FileDownloadUtil {
  FileDownloadUtil._();

  /// SEC-14: 文件名净化（CWE-22/459）——
  /// basename 化（剥目录段）、剔除路径穿越段、替换控制字符与文件系统非法字符、
  /// 超长截断（保留扩展名）、空输入兜底。纯函数可单测。
  static String sanitizeFileName(String raw) {
    var name = (raw).replaceAll('\\', '/');
    // basename：取最后一个路径段
    final segments = name.split('/').where((s) => s.isNotEmpty).toList();
    name = segments.isEmpty ? '' : segments.last;
    // 剔除残余穿越段与非法字符（控制字符 0x00-0x1F 及 <>:"|?*）
    name = name.replaceAll('..', '_');
    name = name.replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), '_');
    name = name.trim();
    if (name.isEmpty || name == '_') {
      return 'file';
    }
    // 超长截断（保留扩展名）
    const maxLen = 128;
    if (name.length > maxLen) {
      final dot = name.lastIndexOf('.');
      final ext = (dot > 0 && dot >= name.length - 8) ? name.substring(dot) : '';
      name = name.substring(0, maxLen - ext.length) + ext;
    }
    return name;
  }

  /// SEC-14: 重名追加序号而非覆盖（exists 探测由调用方注入以便测试）。
  static String dedupeFileName(String name, bool Function(String) exists) {
    if (!exists(name)) {
      return name;
    }
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    var candidate = name;
    var i = 1;
    while (exists(candidate)) {
      candidate = '$base ($i)$ext';
      i++;
    }
    return candidate;
  }

  /// 下载文件并打开
  /// [fileUrl] 完整的文件下载URL
  /// [fileName] 保存的文件名
  /// [onProgress] 下载进度回调 (0.0 ~ 1.0)
  static Future<void> downloadAndOpen(
    String fileUrl,
    String fileName, {
    ValueChanged<double>? onProgress,
  }) async {
    try {
      // 获取临时目录
      final tempDir = await getTemporaryDirectory();
      // SEC-14: 净化文件名，防路径穿越/意外覆盖
      final safeName = sanitizeFileName(fileName);
      final savePath = '${tempDir.path}/$safeName';

      // 检查文件是否已存在
      final file = File(savePath);
      if (await file.exists()) {
        await _openFile(savePath);
        return;
      }

      // 使用 Dio 下载（支持进度回调）
      await Dio().download(
        fileUrl,
        savePath,
        onReceiveProgress: (received, total) {
          if (total > 0 && onProgress != null) {
            onProgress(received / total);
          }
        },
      );

      // 下载完成，打开文件
      await _openFile(savePath);
    } catch (e, s) {
      Get.snackbar(
        '错误'.tr,
        '文件下载失败: @msg'.trParams({'msg': '$e'}),
        backgroundColor: Colors.red,
        colorText: Colors.white,
        duration: const Duration(seconds: 2),
      );
    }
  }

  /// 带进度对话框的下载并打开
  static Future<void> downloadAndOpenWithDialog(
    BuildContext context,
    String fileUrl,
    String fileName,
  ) async {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) =>
          _DownloadProgressDialog(fileUrl: fileUrl, fileName: fileName),
    );
  }

  /// 打开文件
  static Future<void> _openFile(String filePath) async {
    final result = await OpenFilex.open(filePath);
    if (result.type != ResultType.done) {
      Get.snackbar(
        '提示'.tr,
        '无法打开文件: @msg'.trParams({'msg': result.message}),
        backgroundColor: Colors.orange,
        colorText: Colors.white,
      );
    }
  }

  /// 从文件消息的 content JSON 中提取文件URL
  static String buildFileUrl(String? fileUrl) {
    if (fileUrl == null || fileUrl.isEmpty) return '';
    if (fileUrl.startsWith('http://') || fileUrl.startsWith('https://')) {
      return fileUrl;
    }
    return fileUrl;
  }
}

/// 下载进度对话框（带实时更新）
class _DownloadProgressDialog extends StatefulWidget {
  final String fileUrl;
  final String fileName;

  const _DownloadProgressDialog({
    required this.fileUrl,
    required this.fileName,
  });

  @override
  State<_DownloadProgressDialog> createState() =>
      _DownloadProgressDialogState();
}

class _DownloadProgressDialogState extends State<_DownloadProgressDialog> {
  double _progress = 0.0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startDownload();
  }

  Future<void> _startDownload() async {
    try {
      final tempDir = await getTemporaryDirectory();
      // SEC-14: 净化文件名，防路径穿越/意外覆盖
      final savePath =
          '${tempDir.path}/${FileDownloadUtil.sanitizeFileName(widget.fileName)}';

      final file = File(savePath);
      if (await file.exists()) {
        if (mounted) Navigator.of(context).pop();
        await FileDownloadUtil._openFile(savePath);
        return;
      }

      await Dio().download(
        widget.fileUrl,
        savePath,
        onReceiveProgress: (received, total) {
          if (total > 0 && mounted) {
            setState(() => _progress = received / total);
          }
        },
      );

      if (mounted) {
        Navigator.of(context).pop();
        await FileDownloadUtil._openFile(savePath);
      }
    } catch (e, s) {
      if (mounted) {
        setState(() => _error = e.toString());
        // 延迟关闭对话框
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) Navigator.of(context).pop();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async => false,
      child: AlertDialog(
        title: Text('下载文件'.tr),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error != null) ...[
              const Icon(Icons.error_outline, color: Colors.red, size: 32),
              const SizedBox(height: 8),
              Text('下载失败'.tr, style: TextStyle(color: Colors.red, fontSize: 14)),
            ] else ...[
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              const SizedBox(height: 8),
              Text(
                '${widget.fileName}\n${(_progress * 100).toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
