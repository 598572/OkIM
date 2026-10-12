import 'dart:convert';

import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

/// 摘要场景（引用回复、长按预览、合并转发卡片/详情页）的正文生成。
///
/// 目标：任何类型都不泄漏原始 JSON —— 图片显示 [图片]，文件显示 [文件] 文件名，
/// 语音显示 [语音] Xs，位置显示 [位置] 地址，链接显示 [链接] 标题，
/// 聊天记录显示 [聊天记录] N条消息；文本消息 content 即纯文本（见 sendTextMessage），直接展示原文。
String messageContentSummary(
  String content,
  int type, {
  String fallback = '[消息]',
}) {
  final t = MessageType.fromCode(type);
  if (t == MessageType.text) {
    if (content.isEmpty) return '';
    // ch7d：大表情消息（[stk:emoji] 文本约定）预览为 [表情]，不泄漏原文
    if (RegExp(r'^\[stk:.+\]$').hasMatch(content.trim())) return '[表情]';
    return content;
  }
  switch (t) {
    case MessageType.voice:
      final d = _tryJson(content);
      final sec = d?['duration'];
      if (sec is num && sec > 0) return '[语音] ${sec}s';
      return '[语音]';
    case MessageType.file:
      final d = _tryJson(content);
      final name = (d?['fileName'] ?? d?['name']) as String?;
      if (name != null && name.isNotEmpty) return '[文件] $name';
      return '[文件]';
    case MessageType.location:
      final d = _tryJson(content);
      final addr = d?['address'] as String?;
      if (addr != null && addr.isNotEmpty) return '[位置] $addr';
      return '[位置]';
    case MessageType.link:
      final d = _tryJson(content);
      final title = d?['title'] as String?;
      if (title != null && title.isNotEmpty) return '[链接] $title';
      return '[链接]';
    case MessageType.mergeForward:
      final d = _tryJson(content);
      final count = d?['msgCount'];
      final n = count is num ? count.toInt() : (int.tryParse('$count') ?? 0);
      if (n > 0) return '[聊天记录] $n条消息';
      return '[聊天记录]';
    default:
      return MessageType.getSummary(type) == '[消息]'
          ? fallback
          : MessageType.getSummary(type);
  }
}

/// 合并转发内部条目的消息类型。
/// 兼容三种来源：服务端持久化 msgFormat、客户端本地构造 msgType、历史数据 type。
int mergeForwardItemType(Map<String, dynamic> msg) {
  final raw = msg['type'] ?? msg['msgType'] ?? msg['msgFormat'];
  if (raw is int) return raw;
  if (raw is String) return int.tryParse(raw) ?? 1;
  return 1;
}

/// 合并转发内部条目的摘要文本：`昵称: 真实形态`，不泄漏 JSON。
String mergeForwardItemSummary(Map<String, dynamic> msg) {
  final nick = msg['nickname'] as String? ?? '';
  final content = msg['content'] as String? ?? '';
  final summary = messageContentSummary(content, mergeForwardItemType(msg));
  return nick.isEmpty ? summary : '$nick: $summary';
}

/// 图片/视频消息的可展示缩略图 URL（合并转发详情页渲染真实图片用），非图片/无 URL 返回 null。
/// 走查-真机：视频消息必须取封面字段（thumbnail/thumbnailUrl/coverUrl）——
/// 取 url 是视频文件本身（mp4），NetworkImage 加载必失败 →「视频看不到」。
String? messageMediaThumbUrl(String content, int type) {
  final t = MessageType.fromCode(type);
  if (t != MessageType.image && t != MessageType.video) return null;
  final d = _tryJson(content);
  if (d == null) return null;
  final thumb = d['thumbnail'] ?? d['thumbnailUrl'] ?? d['coverUrl'];
  if (thumb is String && thumb.isNotEmpty) return thumb;
  if (t == MessageType.image) {
    final url = d['url'] ?? d['fileUrl'];
    return (url is String && url.isNotEmpty) ? url : null;
  }
  return null; // 视频无封面 → null，渲染类型图标而非加载失败图
}

/// 视频消息的源文件 URL（合并转发详情页点播用），仅视频类型提取，非视频/无 URL 返回 null。
/// CH7W-050 收尾：此前预览页把视频封面当图片放大（「视频是图片」根因）。
String? messageVideoUrl(String content, int type) {
  if (MessageType.fromCode(type) != MessageType.video) return null;
  final d = _tryJson(content);
  if (d == null) return null;
  final url = d['url'] ?? d['fileUrl'];
  return (url is String && url.isNotEmpty) ? url : null;
}

/// 图片消息的原图 URL（全屏查看器专用），仅图片类型提取，非图片/无 URL 返回 null。
/// CH7W-050 真机取证实锤：全屏页此前复用 messageMediaThumbUrl（优先 thumbnail 低清图）
/// ——缩略图本身分辨率有限，「放大不到最大」；列表 tile 用 thumb 快、点开必须切原图。
String? messageOriginalImageUrl(String content, int type) {
  if (MessageType.fromCode(type) != MessageType.image) return null;
  final d = _tryJson(content);
  if (d == null) return null;
  final url = d['url'] ?? d['fileUrl'];
  return (url is String && url.isNotEmpty) ? url : null;
}

Map<String, dynamic>? _tryJson(String content) {
  if (content.isEmpty) return null;
  try {
    final v = jsonDecode(content);
    return v is Map ? Map<String, dynamic>.from(v) : null;
  } catch (_) {
    return null;
  }
}
