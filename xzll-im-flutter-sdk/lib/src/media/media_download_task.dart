import 'media_download_type.dart';

/// 媒体下载任务
class MediaDownloadTask {
  final String msgId;
  final String chatId;
  final String url;
  final MediaDownloadType type;
  final String contentFieldKey;

  const MediaDownloadTask({
    required this.msgId,
    required this.chatId,
    required this.url,
    required this.type,
    required this.contentFieldKey,
  });
}
