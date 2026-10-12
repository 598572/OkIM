import 'dart:io';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'dart:ui' as ui;

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_player/video_player.dart';

enum MediaSendQuality { compressed, original }

extension MediaSendQualityX on MediaSendQuality {
  String get value =>
      this == MediaSendQuality.original ? 'original' : 'compressed';
}

class ProcessedImageResult {
  final String uploadPath;
  final String? localPreviewPath; // 本地缩略图路径，用于发送方气泡即时渲染
  final int width;
  final int height;
  final int size;
  final MediaSendQuality quality;

  const ProcessedImageResult({
    required this.uploadPath,
    this.localPreviewPath,
    required this.width,
    required this.height,
    required this.size,
    required this.quality,
  });
}

class ProcessedVideoResult {
  final String uploadPath;
  final int width;
  final int height;
  final int size;
  final int duration;
  final String? thumbnailPath;
  final MediaSendQuality quality;

  const ProcessedVideoResult({
    required this.uploadPath,
    required this.width,
    required this.height,
    required this.size,
    required this.duration,
    required this.thumbnailPath,
    required this.quality,
  });
}

class MediaPreprocessService {
  Future<ProcessedImageResult> prepareImage(
    String sourcePath, {
    required MediaSendQuality quality,
  }) async {
    final tempDir = await getTemporaryDirectory();

    // 生成缩略图（发送方气泡即时渲染，不依赖网络）
    final thumbPath = path.join(
      tempDir.path,
      'thumb_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    String? localPreviewPath;
    try {
      final thumb = await FlutterImageCompress.compressAndGetFile(
        sourcePath,
        thumbPath,
        minWidth: 300,
        minHeight: 300,
        quality: 60,
        format: CompressFormat.jpeg,
      );
      localPreviewPath = thumb?.path;
    } catch (_) {
      // 缩略图生成失败不影响发送
      debug('缩略图生成失败，继续发送原图');
    }

    if (quality == MediaSendQuality.original) {
      final info = await _readImageInfo(sourcePath);
      return ProcessedImageResult(
        uploadPath: sourcePath,
        localPreviewPath: localPreviewPath,
        width: info.width,
        height: info.height,
        size: await File(sourcePath).length(),
        quality: quality,
      );
    }

    final targetPath = path.join(
      tempDir.path,
      'img_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );

    final compressed = await FlutterImageCompress.compressAndGetFile(
      sourcePath,
      targetPath,
      minWidth: 1440,
      minHeight: 1440,
      quality: 82,
      keepExif: true,
      format: CompressFormat.jpeg,
    );

    final finalPath = compressed?.path ?? sourcePath;
    final info = await _readImageInfo(finalPath);
    return ProcessedImageResult(
      uploadPath: finalPath,
      localPreviewPath: localPreviewPath,
      width: info.width,
      height: info.height,
      size: await File(finalPath).length(),
      quality: quality,
    );
  }

  Future<ProcessedVideoResult> prepareVideo(
    String sourcePath, {
    required MediaSendQuality quality,
    String? thumbnailPath,
    int? duration,
  }) async {
    final originInfo = await _readVideoInfo(sourcePath, duration: duration);

    if (quality == MediaSendQuality.original) {
      return ProcessedVideoResult(
        uploadPath: sourcePath,
        width: originInfo.width,
        height: originInfo.height,
        size: await File(sourcePath).length(),
        duration: originInfo.duration,
        thumbnailPath: thumbnailPath,
        quality: quality,
      );
    }

    await VideoCompress.deleteAllCache();
    final compressed = await VideoCompress.compressVideo(
      sourcePath,
      quality: VideoQuality.MediumQuality,
      includeAudio: true,
      frameRate: 24,
      deleteOrigin: false,
    );

    final finalPath = compressed?.path ?? sourcePath;
    final finalInfo = await _readVideoInfo(
      finalPath,
      duration: originInfo.duration,
    );
    return ProcessedVideoResult(
      uploadPath: finalPath,
      width: finalInfo.width,
      height: finalInfo.height,
      size: await File(finalPath).length(),
      duration: finalInfo.duration,
      thumbnailPath: thumbnailPath,
      quality: quality,
    );
  }

  Future<({int width, int height})> _readImageInfo(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return (width: frame.image.width, height: frame.image.height);
  }

  Future<({int width, int height, int duration})> _readVideoInfo(
    String filePath, {
    int? duration,
  }) async {
    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.file(File(filePath));
      await controller.initialize();
      return (
        width: controller.value.size.width.round(),
        height: controller.value.size.height.round(),
        duration: duration ?? controller.value.duration.inSeconds,
      );
    } finally {
      await controller?.dispose();
    }
  }
}
