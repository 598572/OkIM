import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/media/immersive_image_viewer.dart';
import 'package:xzll_im_flutter_client/widgets/media/video_player_screen.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:xzll_im_flutter_client/widgets/voice/voice_player.dart';
import 'utils/message_content_summary.dart';

/// 合并转发预览页面
/// 对标微信：显示 [聊天记录] 卡片，点击展开查看详情
class MergeForwardPreviewPage extends StatefulWidget {
  final List<Map<String, dynamic>> messages; // 合并的消息列表

  const MergeForwardPreviewPage({super.key, required this.messages});

  @override
  State<MergeForwardPreviewPage> createState() =>
      _MergeForwardPreviewPageState();
}

class _MergeForwardPreviewPageState extends State<MergeForwardPreviewPage> {
  /// 发言人头像缓存（userId → url）：服务端新消息带 avatarUrl 直接用；
  /// 存量/缺头像的批量查用户信息补齐（走查8轮：不再只显示首字母）
  final Map<String, String> _avatars = {};

  @override
  void initState() {
    super.initState();
    _fillAvatars();
  }

  Future<void> _fillAvatars() async {
    final missing = <String>{};
    for (final msg in widget.messages) {
      final url = msg['avatarUrl']?.toString() ?? '';
      final userId = msg['fromUserId']?.toString() ?? '';
      if (url.isNotEmpty && userId.isNotEmpty) {
        _avatars[userId] = url;
      } else if (userId.isNotEmpty && !_avatars.containsKey(userId)) {
        missing.add(userId);
      }
    }
    if (missing.isNotEmpty) {
      try {
        final users = await UserInfoService.batchGetUserInfo(missing.toList());
        if (mounted) {
          setState(() {
            for (final e in users.entries) {
              final url = e.value.headImage ?? '';
              if (url.isNotEmpty) _avatars[e.key] = url;
            }
          });
        }
      } catch (_) {
        // 头像补齐失败保持首字母兜底
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text('聊天记录'.tr),
        // CH7W-042：AppBar 白底 → 语义导航栏背景令牌
        backgroundColor: isDark ? Colors.grey[900] : OkColors.bgNav,
        foregroundColor: isDark ? Colors.white : OkColors.textPrimary,
        elevation: 0.5,
      ),
      body: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: widget.messages.length,
        separatorBuilder: (_, __) => Divider(
          height: 1,
          indent: 64,
          color: isDark ? Colors.white12 : Colors.grey[200],
        ),
        itemBuilder: (context, index) {
          final msg = widget.messages[index];
          return _buildMessageItem(context, msg, isDark, index);
        },
      ),
    );
  }

  Widget _buildMessageItem(
    BuildContext context,
    Map<String, dynamic> msg,
    bool isDark,
    int index,
  ) {
    final nickname = msg['nickname'] as String? ?? '未知用户'.tr;
    final content = msg['content'] as String? ?? '';
    // 类型 key 兼容服务端 msgFormat / 客户端本地构造 msgType / 历史 type
    // （修复前写死 msg['type']，恒为 null → 一律按文本渲染 → 非文字消息泄漏原始 JSON）
    final type = mergeForwardItemType(msg);
    final fromUserId = msg['fromUserId']?.toString() ?? '';
    final avatarUrl = msg['avatarUrl'] as String? ?? _avatars[fromUserId] ?? '';
    debug(
      '🔍 合并转发条目头像: from=$fromUserId raw=$avatarUrl '
      'resolve=${ApiConstants.resolveMediaUrl(avatarUrl)}',
    );

    // 图片/视频：渲染真实缩略图；视频点进播放器、图片点沉浸式放大；
    // 语音：时长胶囊点击播放（含播放态视觉反馈）；其余类型显示真实形态摘要
    Widget body;
    final mediaThumbRaw = messageMediaThumbUrl(content, type);
    final mediaThumb = mediaThumbRaw == null
        ? null
        : ApiConstants.resolveMediaUrl(mediaThumbRaw);
    if (mediaThumb != null) {
      debug('🔍 合并转发条目缩略图: type=$type raw=$mediaThumbRaw resolve=$mediaThumb');
    }
    // CH7W-050 收尾：视频条目必须走播放器（此前把封面当图片放大 →「视频是图片」）
    final videoRaw = messageVideoUrl(content, type);
    if (videoRaw != null) {
      body = GestureDetector(
        key: Key('mf_media_$index'),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => VideoPlayerScreen(
              videoUrl: ApiConstants.resolveMediaUrl(videoRaw),
            ),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 140,
            height: 100,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (mediaThumb != null)
                  Image.network(
                    mediaThumb,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        ColoredBox(color: Colors.black26),
                  )
                else
                  const ColoredBox(
                    color: Colors.black26,
                    child: Center(
                      child: Icon(Icons.movie, color: Colors.white70),
                    ),
                  ),
                const Center(
                  child: Icon(
                    Icons.play_circle_fill,
                    size: 40,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (mediaThumb != null) {
      body = GestureDetector(
        // 与视频分支共用 mf_media_{index} 标识：都是可点击媒体块
        key: Key('mf_media_$index'),
        // 走查8轮：转发记录里的图片支持点击放大；
        // CH7W-050 收尾：换微信式黑底沉浸式查看器（旧页面白底带导航栏不像全屏）；
        // 全屏加载原图 URL（thumbnail 是低清预览，放不大），缺失时兜底缩略图
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ImmersiveImageViewer(
              url: messageOriginalImageUrl(content, type) ?? mediaThumb,
            ),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.network(
            mediaThumb,
            width: 140,
            height: 100,
            fit: BoxFit.cover,
            loadingBuilder: (_, child, progress) => progress == null
                ? child
                : SizedBox(
                    width: 140,
                    height: 100,
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: isDark ? Colors.white70 : Colors.grey,
                        ),
                      ),
                    ),
                  ),
            errorBuilder: (_, __, err) {
              debug('❌ 缩略图加载失败: $err, url=$mediaThumb');
              return _buildSummary(content, type, isDark);
            },
          ),
        ),
      );
    } else if (type == 2) {
      // 语音：时长胶囊 + 点击播放；msgId 稳定（此前 identityHashCode(this) 每次 build 变化，
      // 播放态无法与条目关联 → 图标无反馈，「点了没反应」观感）
      final rawMsgId = msg['msgId']?.toString() ?? '';
      body = _VoiceItem(
        content: content,
        isDark: isDark,
        msgId: rawMsgId.isNotEmpty ? rawMsgId : 'mf_fwd_voice_$index',
      );
    } else {
      body = _buildSummary(content, type, isDark);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 头像（CH7W-065：影子收编 OkAvatar，尺寸 36→归档 m(32)；
          // 原 grey 素底改按名稳定取色彩底；resolveMediaUrl 归一化保留，
          // 加载失败由组件 errorWidget 兜底首字母，替代旧 onError 日志监听）
          OkAvatar(
            name: nickname,
            imageUrl: avatarUrl.isNotEmpty
                ? ApiConstants.resolveMediaUrl(avatarUrl)
                : null,
            size: OkAvatarSize.m,
          ),
          const SizedBox(width: 10),
          // 昵称 + 真实形态内容
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nickname,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.grey[400] : Colors.grey[600],
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                body,
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 非图片/视频（或缩略图加载失败）的统一摘要文本：各类型显示各自真实形态，不泄漏 JSON。
  Widget _buildSummary(String content, int type, bool isDark) {
    return Text(
      messageContentSummary(content, type),
      style: TextStyle(
        fontSize: 15,
        color: isDark ? Colors.white : Colors.black87,
      ),
      maxLines: 5,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 语音条目（走查8轮：转发记录里的语音显示时长 + 点击播放）；
/// CH7W-050 收尾：播放态由 VoicePlayer 单例驱动 ▶↔⏸ 切换，
/// 否则媒体静音场景下「点了没反应」无从分辨
class _VoiceItem extends StatefulWidget {
  final String content;
  final bool isDark;
  final String msgId;

  const _VoiceItem({
    required this.content,
    required this.isDark,
    required this.msgId,
  });

  @override
  State<_VoiceItem> createState() => _VoiceItemState();
}

class _VoiceItemState extends State<_VoiceItem> {
  ({String url, int duration}) _meta() {
    try {
      final data = jsonDecode(widget.content);
      if (data is Map<String, dynamic>) {
        final duration = int.tryParse(data['duration']?.toString() ?? '') ?? 0;
        // 走查9轮：服务端存的 URL 可能是旧 IP（120.46.85.43）——聊天页能播
        // 靠 SDK 下载器 normalize+本地缓存，预览页直接播必须归一化
        final rawUrl =
            data['url']?.toString() ?? data['filePath']?.toString() ?? '';
        return (url: ApiConstants.resolveMediaUrl(rawUrl), duration: duration);
      }
    } catch (_) {}
    return (url: '', duration: 0);
  }

  /// 下载语音到本地临时目录（按 URL hash 缓存，已存在跳过）；失败返回 null。
  /// 走查-真机：just_audio 播 http 需服务器 Range 支持，网关不支持 → 先下载本地。
  Future<String?> _downloadVoice(String url) async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/voice_${url.hashCode.toRadixString(16)}.m4a',
      );
      if (file.existsSync() && file.lengthSync() > 0) {
        debug('🔍 语音缓存命中: $file');
        return file.path;
      }
      debug('🔍 语音下载开始: $url');
      final resp = await http.get(Uri.parse(url));
      debug(
        '🔍 语音下载响应: status=${resp.statusCode} bytes=${resp.bodyBytes.length}',
      );
      if (resp.statusCode != 200) return null;
      await file.writeAsBytes(resp.bodyBytes);
      debug('🔍 语音下载完成: $file');
      return file.path;
    } catch (e) {
      debug('🔍 语音下载异常: $e');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = _meta();
    final player = VoicePlayer();
    return AnimatedBuilder(
      // 单例两个 notifier 合并监听：msgId 变化（停旧播新）与 playing 翻转（暂停/续播）
      animation: Listenable.merge([player.playingMsgId, player.playing]),
      builder: (context, _) {
        final playingThis = player.isPlaying(widget.msgId);
        return GestureDetector(
          onTap: () async {
            if (meta.url.isEmpty) {
              Get.snackbar(
                '提示'.tr,
                '语音文件地址无效'.tr,
                duration: const Duration(seconds: 1),
              );
              return;
            }
            // 走查-真机：just_audio 播 http URL 需要服务器支持 Range（网关忽略
            // Range 返回 200 全量 → 播放失败）；对齐聊天页先下载本地再播
            // （媒体 URL 无鉴权，200 已验证）
            final localPath = await _downloadVoice(meta.url);
            if (!context.mounted) return;
            if (localPath == null) {
              Get.snackbar(
                '提示'.tr,
                '语音下载失败，请重试'.tr,
                duration: const Duration(seconds: 1),
              );
              return;
            }
            // VoicePlayer.play 内置微信语义：播同一条再点=暂停，再点=续播
            await player.play(widget.msgId, localPath, duration: meta.duration);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: playingThis
                  ? Colors.blue.withValues(alpha: widget.isDark ? 0.25 : 0.12)
                  : (widget.isDark ? Colors.grey[800] : Colors.grey[200]),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  playingThis ? Icons.pause : Icons.play_arrow,
                  size: 18,
                  color: widget.isDark ? Colors.white70 : Colors.black54,
                ),
                const SizedBox(width: 4),
                Text(
                  meta.duration > 0 ? '${meta.duration}"' : '语音'.tr,
                  style: TextStyle(
                    fontSize: 14,
                    color: widget.isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
