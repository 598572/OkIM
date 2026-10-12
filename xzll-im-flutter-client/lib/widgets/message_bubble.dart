import 'dart:convert';
import 'dart:ui' show FontFeature;
import 'dart:ui' as ui;
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/ai_answer_card.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/media/fullscreen_media_viewer.dart';
import 'package:xzll_im_flutter_client/widgets/media/video_player_screen.dart';
import 'package:xzll_im_flutter_client/screens/chat/merge_forward_preview_page.dart';
import 'package:xzll_im_flutter_client/widgets/voice/voice_player.dart';
import 'package:xzll_im_flutter_client/widgets/voice/voice_wave_bar.dart';
import 'package:xzll_im_flutter_client/utils/file_download_util.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/read_count_text.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_content_summary.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/deliv_status_mapper.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/media_message_size.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/sticker_parser.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_deliv_state.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/theme/theme_controller.dart';

/// 消息气泡组件
class MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final bool isMe;
  final VoidCallback? onRetry;
  final String? myAvatarUrl; // 我的头像URL
  final String? otherAvatarUrl; // 对方头像URL
  final String? otherDisplayName; // 对方显示名称
  final String? replyToUserName; // 引用条发送者显示名（渲染端解析，未传则显示 replyToUser 原值）
  final bool showSenderName; // 是否显示发送者昵称（群聊时为true）
  final VoidCallback? onReplyQuoteTap; // 点击引用回复条的回调
  final ValueChanged<String>? onCitationTap; // M2：点击 AI 回答卡依据 pill（传 msgId）
  final List<String> allMediaUrls; // 当前聊天中所有图片/视频URL列表
  final bool isGroupChat; // 群聊（展示已读人数）
  final int? memberCount; // 群成员数（含发送者的全量，展示已读 N/M 时内部再排除发送者）
  final VoidCallback? onReadDetailTap; // 点击已读人数进详情页

  const MessageBubble({
    super.key,
    required this.message,
    required this.isMe,
    this.onRetry,
    this.myAvatarUrl,
    this.otherAvatarUrl,
    this.otherDisplayName,
    this.replyToUserName,
    this.showSenderName = false,
    this.onReplyQuoteTap,
    this.onCitationTap,
    this.allMediaUrls = const [],
    this.isGroupChat = false,
    this.memberCount,
    this.onReadDetailTap,
    this.tapEnabled = true,
    this.showTimestamp = true,
  });

  /// 整泡 tap 热区开关：多选模式下置 false（内层 tap 移除后外层
  /// OkLongPress 才能赢得 arena 勾选消息——review 实锤：内层 tap 存在时
  /// 即便空实现也会吞掉外层 tap，导致「多选模式点气泡选不中」）
  final bool tapEnabled;

  /// 是否在气泡下方显示时间戳（CH7W-039）。
  ///
  /// 列表层按 TimeDividerPolicy 判定：分割线后第一条消息显示时间，
  /// 连续消息隐藏（与 5 分钟分割线共用策略，消除每条消息都带时间的噪音）。
  /// 隐藏的只是时间文本，已读/失败状态行（OkDelivState）始终保留。
  final bool showTimestamp;

  bool get _isSystemOrRecall =>
      message.type == MessageType.system.code ||
      message.type == MessageType.recall.code ||
      // 兜底：重进页面从本地 DB 加载时，撤回消息 type 可能仍是原类型(图片/文本)，
      // 但 status==withdraw 是持久的(_mergeMessageRow 里 status 只升不降)。
      // 按 status 兜底渲染，避免重进页面撤回气泡不闭环。
      // 注：未选"DB 持久化 type=recall"是因为 _mergeMessageRow 在重复推送时会用
      // 原始 type 覆盖撤回 type(只有 status 是 sticky)，那样对重复推送脆弱。
      message.status == MessageStatus.withdraw;

  bool get _isCall => message.type == MessageType.call.code;

  /// 大表情（[stk:emoji] 约定文本）：整条消息按 44px 大 emoji 渲染（照稿 .sticker）
  String? get _stickerEmoji => StickerParser.parse(message.content);

  @override
  Widget build(BuildContext context) {
    // 系统消息和撤回消息：不显示头像和气泡框，居中灰色小字
    if (_isSystemOrRecall) {
      return _buildSystemOrRecallMessage();
    }
    // 通话消息：按稿 .call-card 渲染（图标+时长/结果，随发送方向对齐的卡片气泡）
    if (_isCall) {
      return _buildCallMessage();
    }

    // 其他消息类型：保持现有的头像+气泡+消息状态布局
    return Container(
      // CH7W-067：垂直 4→2——相邻消息净空 8→4px，对齐微信紧凑观感（作者反馈
      // 「上下间距过大，和通讯录保持合理范围」）；左右留白不动
      margin: EdgeInsets.only(
        top: 2,
        bottom: 2,
        left: isMe ? 80 : 16,
        right: isMe ? 16 : 80,
      ),
      child: Row(
        mainAxisAlignment: isMe
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isMe) ...[_buildAvatar(), const SizedBox(width: 8)],
          Flexible(
            child: Column(
              crossAxisAlignment: isMe
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                if (!isMe && showSenderName && otherDisplayName != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      otherDisplayName!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: OkColors.textSecondary,
                      ),
                    ),
                  ),
                _buildMessageBubble(context),
                const SizedBox(height: 2),
                _buildMessageInfo(),
              ],
            ),
          ),
          if (isMe) ...[const SizedBox(width: 8), _buildAvatar()],
        ],
      ),
    );
  }

  // ==================== 系统消息 / 撤回消息 ====================

  Widget _buildSystemOrRecallMessage() {
    final context = Get.context;
    final isDark =
        context != null && Theme.of(context).brightness == Brightness.dark;

    final String displayText;
    // 撤回判定：type==recall(live 路径,statusListener 已置)或 status==withdraw
    // (重进页面从 DB 加载，type 可能仍是原类型)。两路统一用 isMe 格式化文案。
    final isRecall =
        message.type == MessageType.recall.code ||
        message.status == MessageStatus.withdraw;
    if (isRecall) {
      displayText = isMe
          ? '你撤回了一条消息'.tr
          : '@name撤回了一条消息'.trParams({'name': otherDisplayName ?? '对方'.tr});
    } else {
      displayText = message.content;
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 40),
      alignment: Alignment.center,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          // 按稿：系统灰条 = text-2 13% 底 + 胶囊圆角
          color: isDark
              ? Colors.white.withOpacity(0.08)
              : OkColors.textSecondary.withOpacity(0.13),
          borderRadius: BorderRadius.circular(OkRadius.pill),
        ),
        child: Text(
          displayText,
          style: TextStyle(
            fontSize: 12,
            color: isDark ? Colors.grey[400] : OkColors.textSecondary,
          ),
        ),
      ),
    );
  }

  // ==================== 通话消息 ====================

  /// 通话记录卡（照稿 .call-card：图标 + 文案 + 时长，随发送方向对齐）。
  /// 文案沿用 getCallSummary（已含通话类型与时长），图标区分群/单聊。
  Widget _buildCallMessage() {
    final text = MessageType.getCallSummary(message.content);
    // feat-call-group 8.1：群通话（payload 含 groupId）用群图标区分，单聊保持电话图标
    final payload = CallPayload.tryParse(message.content);
    final icon = (payload?.isGroup ?? false)
        ? Icons.groups
        : Icons.phone_outlined;
    final textColor = isMe ? _sentBubbleTextColor() : OkColors.textPrimary;
    return Container(
      margin: EdgeInsets.only(
        top: 4,
        bottom: 4,
        left: isMe ? 80 : 48,
        right: isMe ? 48 : 80,
      ),
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: _getBubbleColor(),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(OkRadius.r8),
            topRight: const Radius.circular(OkRadius.r8),
            bottomLeft: Radius.circular(isMe ? OkRadius.r8 : OkRadius.r4),
            bottomRight: Radius.circular(isMe ? OkRadius.r4 : OkRadius.r8),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: OkColors.primary),
            const SizedBox(width: 8),
            // 通话结果摘要（含时长，tabular 数字对齐，照稿 .dur 语义）
            Text(
              text,
              style: TextStyle(
                fontSize: 13,
                color: textColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== 头像 ====================

  Widget _buildAvatar() {
    final avatarUrl = isMe ? myAvatarUrl : otherAvatarUrl;
    final displayName = isMe ? '我'.tr : (otherDisplayName ?? '对'.tr);

    // CH7W-053：全端头像统一方形圆角（微信语义），不再圆形
    // CH7W-062：36→40 对齐列表档位（气泡 40 属正文行内档）
    // CH7W-065：影子收编 OkAvatar——取色统一走 avatarColorFor（§1.1），
    // 缓存图 + 加载失败/空 URL 兜底首字母由组件内置；尺寸归档 l(40)
    return OkAvatar(
      name: displayName,
      imageUrl: avatarUrl,
      size: OkAvatarSize.l,
    );
  }

  // ==================== 气泡 ====================

  Widget _buildMessageBubble(BuildContext context) {
    return GestureDetector(
      // 整泡热区（opaque）：语音消息点击整泡播放/暂停，失败消息点击整泡重发，
      // 不再依赖内容像素（原 deferToChild 只有 icon/波形/时长可点）。
      // 多选模式（tapEnabled=false）不注册 tap：注册即赢 arena，会吞外层勾选。
      behavior: HitTestBehavior.opaque,
      onTap: tapEnabled
          ? () {
              if (message.type == MessageType.voice.code) {
                _handleVoiceTap();
              } else if (message.status == MessageStatus.fail &&
                  onRetry != null) {
                onRetry!();
              }
            }
          : null,
      child: Container(
        padding: _getBubblePadding(),
        decoration: BoxDecoration(
          color: _getBubbleColor(),
          // 按稿 2.5：r-8 主圆角 + 尾部角 3-4dp（r-4），方向由 isMine 决定
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(OkRadius.r8),
            topRight: const Radius.circular(OkRadius.r8),
            bottomLeft: Radius.circular(isMe ? OkRadius.r8 : OkRadius.r4),
            bottomRight: Radius.circular(isMe ? OkRadius.r4 : OkRadius.r8),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 引用回复条（如有）
                  if (message.replyToMsgId != null &&
                      message.replyToMsgId!.isNotEmpty)
                    _buildReplyQuote(),
                  // 消息正文
                  _buildContentByType(context),
                ],
              ),
            ),
            if (isMe && message.status == MessageStatus.fail) ...[
              const SizedBox(width: 8),
              const Icon(Icons.error_outline, color: OkColors.danger, size: 16),
            ],
          ],
        ),
      ),
    );
  }

  EdgeInsetsGeometry _getBubblePadding() {
    // 图片类型不需要文字padding
    if (message.type == MessageType.image.code ||
        message.type == MessageType.video.code) {
      return const EdgeInsets.all(2);
    }
    // 大表情：照稿 .ok-bubble.stk 的 6×8 紧凑内边距
    if (_stickerEmoji != null) {
      return const EdgeInsets.symmetric(horizontal: 8, vertical: 6);
    }
    // 按稿 2.5：内边距 10×12
    return const EdgeInsets.symmetric(horizontal: 12, vertical: 10);
  }

  Color? _getBubbleColor() {
    // emoji不需要气泡背景色
    if (message.type == MessageType.emoji.code) {
      return Colors.transparent;
    }
    // 大表情（[stk:emoji] 文本约定）不需要气泡底色（照稿 .sticker）
    if (_stickerEmoji != null) {
      return Colors.transparent;
    }
    if (isMe) {
      // 自己气泡：读 ThemeController 皮肤色（默认 green = --ds-bubble-sent #95EC69），
      // 未注册时回退设计默认令牌（保证单测/独立预览可用）
      if (Get.isRegistered<ThemeController>()) {
        return Get.find<ThemeController>().sentBubbleColor;
      }
      return OkColors.bubbleSent;
    }
    // 对方气泡使用主题cardColor适配暗黑模式
    final context = Get.context;
    if (context != null) {
      return Theme.of(context).cardColor;
    }
    return Colors.grey[200];
  }

  /// 自己气泡文字色：读 ThemeController（dark 皮肤配白字，其余深字）；
  /// 未注册时回退 --ds-text-1。
  static Color _sentBubbleTextColor() {
    if (Get.isRegistered<ThemeController>()) {
      return Get.find<ThemeController>().sentBubbleTextColor;
    }
    return OkColors.textPrimary;
  }

  // ==================== 按类型分支渲染内容 ====================

  Widget _buildContentByType(BuildContext context) {
    // M2：AI 回答卡（msgFormat=21，机器人群回答）——正文+逐条依据 pill（每条
    // 点击跳原消息）。解析失败（老数据/脏数据）回退纯文本渲染，不崩。
    if (message.type == _aiAnswerCardType) {
      final card = AiAnswerCard.tryParse(message.content);
      if (card != null) {
        return _buildAiAnswerCardContent(card);
      }
    }
    final type = MessageType.fromCode(message.type);

    switch (type) {
      case MessageType.text:
        return _buildTextContent();
      case MessageType.image:
        return _buildImageContent(context);
      case MessageType.voice:
        return _buildVoiceContent(context);
      case MessageType.video:
        return _buildVideoContent(context);
      case MessageType.file:
        return _buildFileContent(context);
      case MessageType.location:
        return _buildLocationContent();
      case MessageType.emoji:
        return _buildEmojiContent();
      case MessageType.link:
        return _buildLinkContent();
      case MessageType.mergeForward:
        return _buildMergeForwardContent(context);
      default:
        return _buildTextContent();
    }
  }

  // ---------- 0. AI 回答卡（msgFormat=21，M2） ----------

  /// 与服务端 MsgFormatEnum.AI_ANSWER_CARD 对齐（不在 MessageType 枚举内：
  /// 仅机器人回答使用，解析失败回退纯文本，不进 unknown 分支）
  static const int _aiAnswerCardType = 21;

  Widget _buildAiAnswerCardContent(AiAnswerCard card) {
    final context = Get.context;
    final textColor = isMe
        ? _sentBubbleTextColor()
        : (context != null
              ? Theme.of(context).colorScheme.onSurface
              : Colors.black87);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(card.text,
            style: TextStyle(color: textColor, fontSize: 16, height: 1.4)),
        if (card.citations.isNotEmpty) ...[
          const SizedBox(height: OkSpacing.s8),
          // Wrap 会把卡片最大宽约束传给 pill；pill 内 Flexible 收缩省略
          Wrap(
            spacing: OkSpacing.s8,
            runSpacing: OkSpacing.s8,
            children: [for (final c in card.citations) _aiCitationPill(c)],
          ),
        ],
      ],
    );
  }

  /// 依据 pill：与助手面板引用 pill 同款视觉（primarySoft 底 + 链接图标 +
  /// 人话标签），点击回调 onCitationTap(msgId) 跳原消息
  Widget _aiCitationPill(AiAnswerCardCitation c) {
    return InkWell(
      borderRadius: BorderRadius.circular(OkRadius.pill),
      onTap:
          onCitationTap == null ? null : () => onCitationTap!(c.msgId),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: OkColors.primarySoft,
          borderRadius: BorderRadius.circular(OkRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.link, size: 12, color: OkColors.primaryInk),
            const SizedBox(width: OkSpacing.s4),
            Flexible(
              child: Text(c.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11,
                      height: 1,
                      fontWeight: FontWeight.w500,
                      color: OkColors.primaryInk)),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 1. text ----------  // @mention 正则：@ 后跟受限字符集（词字符 + CJK + 常用 emoji 区段）。
  // CH7W-069 演进：旧 @[\w一-鿿]+ 遇 emoji 昵称断链；改 @\S+ 后中文标点
  // 紧跟昵称（「@张三，明天」）会整句染蓝——收敛为字符类兼顾两端
  static final RegExp _mentionRegex =
      RegExp(r'@[\w一-鿿\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]+',
          unicode: true);

  Widget _buildTextContent() {
    final context = Get.context;
    final textColor = isMe
        ? _sentBubbleTextColor()
        : (context != null
              ? Theme.of(context).colorScheme.onSurface
              : Colors.black87);
    // CH7W-069：@ 高亮收发统一蓝色（微信基准的链接蓝）——白色 on 浅紫气泡
    // 对比度不足，真机验证「看起来没变化」后修正
    final mentionColor = Colors.blue;

    final content = message.content;

    // 大表情约定文本：整条按 44px 大 emoji 渲染（照稿 .ok-bubble .sticker）
    final sticker = _stickerEmoji;
    if (sticker != null) {
      return Text(sticker, style: const TextStyle(fontSize: 44, height: 1));
    }

    final matches = _mentionRegex.allMatches(content);

    if (matches.isEmpty) {
      return Text(content, style: TextStyle(color: textColor, fontSize: 16));
    }

    final spans = <TextSpan>[];
    int lastEnd = 0;
    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.add(
          TextSpan(
            text: content.substring(lastEnd, match.start),
            style: TextStyle(color: textColor, fontSize: 16),
          ),
        );
      }
      spans.add(
        TextSpan(
          text: match.group(0),
          style: TextStyle(
            color: mentionColor,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      lastEnd = match.end;
    }
    if (lastEnd < content.length) {
      spans.add(
        TextSpan(
          text: content.substring(lastEnd),
          style: TextStyle(color: textColor, fontSize: 16),
        ),
      );
    }

    return RichText(text: TextSpan(children: spans));
  }

  // ---------- 2. image ----------
  Widget _buildImageContent(BuildContext context) {
    final imageData = _safeParseJson(message.content);
    final thumbnailUrl = imageData?['thumbnailUrl'] as String? ?? '';
    final imageUrl =
        imageData?['url'] as String? ??
        imageData?['fileUrl'] as String? ??
        message.content;
    final displayUrl = thumbnailUrl.isNotEmpty ? thumbnailUrl : imageUrl;
    final isOriginal = imageData?['quality'] == 'original';
    final localThumbnail = imageData?['localThumbnailPath'] as String? ?? '';
    final (jsonW, jsonH) = _mediaSizeFromJson(imageData);
    final hasLocalFile =
        localThumbnail.isNotEmpty && File(localThumbnail).existsSync();

    // CH7W-040：按原始宽高比等比缩放（长边≤240、短边≥80）。宽高信息优先取
    // contentJson（转发消息/未来服务端携带），本地文件异步读真实尺寸
    // （仅自己刚发的消息有本地缩略图，其余兜底 200×200）。
    final Widget body;
    if (hasLocalFile && (jsonW == null || jsonH == null)) {
      body = FutureBuilder<Size>(
        future: _readLocalMediaSize(localThumbnail),
        builder: (context, snap) {
          final raw = snap.data;
          return _buildImageBubble(
            context,
            size: MediaMessageSize.scaleForDisplay(
              width: raw?.width.round(),
              height: raw?.height.round(),
            ),
            imageUrl: imageUrl,
            displayUrl: displayUrl,
            localThumbnail: localThumbnail,
            isOriginal: isOriginal,
            allMediaUrls: allMediaUrls,
          );
        },
      );
    } else {
      body = _buildImageBubble(
        context,
        size: MediaMessageSize.scaleForDisplay(width: jsonW, height: jsonH),
        imageUrl: imageUrl,
        displayUrl: displayUrl,
        localThumbnail: localThumbnail,
        isOriginal: isOriginal,
        allMediaUrls: allMediaUrls,
      );
    }
    return body;
  }

  Widget _buildImageBubble(
    BuildContext context, {
    required Size size,
    required String imageUrl,
    required String displayUrl,
    required String localThumbnail,
    required bool isOriginal,
    required List<String> allMediaUrls,
  }) {
    // 构建所有图片URL列表（用于左右滑动）
    final mediaUrls = allMediaUrls.isNotEmpty ? allMediaUrls : [imageUrl];
    final initialIndex = mediaUrls.indexOf(imageUrl);

    // 构建图片 Widget：优先本地文件，回退网络
    Widget buildImageWidget(String url) {
      if (localThumbnail.isNotEmpty && File(localThumbnail).existsSync()) {
        return Image.file(
          File(localThumbnail),
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) {
            return _buildNetworkImage(url);
          },
        );
      }
      return _buildNetworkImage(url);
    }

    return GestureDetector(
      onTap: () {
        if (imageUrl.isEmpty) {
          Get.snackbar('提示'.tr, '图片地址无效'.tr, duration: const Duration(seconds: 1));
          return;
        }
        // 全屏预览图片 - 支持左右滑动切换
        final localPaths = <String, String>{};
        if (localThumbnail.isNotEmpty && File(localThumbnail).existsSync()) {
          localPaths[imageUrl] = localThumbnail;
        }
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => FullscreenMediaViewer(
              mediaUrls: mediaUrls,
              initialIndex: initialIndex >= 0 ? initialIndex : 0,
              isVideo: false,
              localPaths: localPaths,
            ),
          ),
        );
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              displayUrl.isEmpty
                  ? Container(
                      color: Colors.grey[300],
                      child: const Icon(
                        Icons.broken_image,
                        size: 48,
                        color: Colors.grey,
                      ),
                    )
                  : buildImageWidget(displayUrl),
              if (isOriginal)
                Positioned(left: 8, bottom: 8, child: _buildQualityBadge('原图'.tr)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNetworkImage(String url) {
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) {
        return Container(
          color: Colors.grey[300],
          child: const Icon(Icons.broken_image, size: 48, color: Colors.grey),
        );
      },
    );
  }

  // ---------- 3. voice ----------
  Widget _buildVoiceContent(BuildContext context) {
    final meta = _voiceMeta();
    if (meta.url.isEmpty) {
      // 纯文本，无法解析
      return Text(
        '[语音消息]'.tr,
        style: TextStyle(
          color: isMe
              ? _sentBubbleTextColor()
              : Theme.of(context).colorScheme.onSurface,
          fontSize: 16,
        ),
      );
    }

    final textColor = isMe
        ? _sentBubbleTextColor()
        : Theme.of(context).colorScheme.onSurface;

    // 播放器单例：整泡点击由外层 _buildMessageBubble 处理（_handleVoiceTap），
    // 这里只渲染播放状态。同时监听 msgId 与 playing，暂停态能正确还原图标/波形。
    final voicePlayer = VoicePlayer();
    return AnimatedBuilder(
      animation: Listenable.merge([
        voicePlayer.playingMsgId,
        voicePlayer.playing,
      ]),
      builder: (context, _) {
        final isPlaying = voicePlayer.isPlaying(message.clientMsgId);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isPlaying ? Icons.pause : Icons.play_arrow,
              color: textColor,
              size: 24,
            ),
            const SizedBox(width: 4),
            VoiceWaveBar(
              isPlaying: isPlaying,
              activeColor: OkColors.primary,
              inactiveColor: textColor,
            ),
            const SizedBox(width: 8),
            Text(
              "${meta.duration}''",
              style: TextStyle(color: textColor, fontSize: 14),
            ),
          ],
        );
      },
    );
  }

  /// 解析语音消息元信息：本地缓存路径优先，其次 url/filePath。
  ({String url, int duration}) _voiceMeta() {
    final data = _safeParseJson(message.content);
    if (data == null || data['duration'] == null) {
      return (url: '', duration: 0);
    }
    final duration = (data['duration'] is int)
        ? data['duration'] as int
        : (int.tryParse(data['duration'].toString()) ?? 0);
    final localVoicePath = data['localVoicePath'] as String? ?? '';
    if (localVoicePath.isNotEmpty && File(localVoicePath).existsSync()) {
      return (url: localVoicePath, duration: duration);
    }
    return (
      url: data['url'] as String? ?? data['filePath'] as String? ?? '',
      duration: duration,
    );
  }

  /// 语音点击：整泡热区（外层 opaque GestureDetector 上提）。
  /// 空 URL 守卫 + 播放/暂停/续播（微信语义：播完停、再点续播、换条停旧播新）。
  void _handleVoiceTap() {
    final meta = _voiceMeta();
    if (meta.url.isEmpty) {
      Get.snackbar('提示'.tr, '语音文件地址无效'.tr, duration: const Duration(seconds: 1));
      return;
    }
    VoicePlayer().play(message.clientMsgId, meta.url, duration: meta.duration);
  }

  // ---------- 4. video ----------
  Widget _buildVideoContent(BuildContext context) {
    final data = _safeParseJson(message.content);
    final String coverUrl =
        data?['thumbnail'] as String? ??
        data?['thumbnailUrl'] as String? ??
        data?['coverUrl'] as String? ??
        '';
    final int duration = (data?['duration'] is int)
        ? data!['duration'] as int
        : (int.tryParse(data?['duration']?.toString() ?? '0') ?? 0);
    final isOriginal = data?['quality'] == 'original';
    final localThumbnail =
        data?['localThumbnailPath'] as String? ??
        data?['thumbnailPath'] as String? ??
        '';
    final (jsonW, jsonH) = _mediaSizeFromJson(data);
    final hasLocalFile =
        localThumbnail.isNotEmpty && File(localThumbnail).existsSync();

    // 构建视频URL
    final videoUrl =
        data?['url'] as String? ??
        data?['videoUrl'] as String? ??
        data?['fileUrl'] as String? ??
        message.content;

    // CH7W-040：封面与图片同策略——等比缩放，本地缩略图异步读真实尺寸
    final Widget body;
    if (hasLocalFile && (jsonW == null || jsonH == null)) {
      body = FutureBuilder<Size>(
        future: _readLocalMediaSize(localThumbnail),
        builder: (context, snap) {
          final raw = snap.data;
          return _buildVideoBubble(
            context,
            size: MediaMessageSize.scaleForDisplay(
              width: raw?.width.round(),
              height: raw?.height.round(),
            ),
            coverUrl: coverUrl,
            videoUrl: videoUrl,
            localThumbnail: localThumbnail,
            isOriginal: isOriginal,
            duration: duration,
          );
        },
      );
    } else {
      body = _buildVideoBubble(
        context,
        size: MediaMessageSize.scaleForDisplay(width: jsonW, height: jsonH),
        coverUrl: coverUrl,
        videoUrl: videoUrl,
        localThumbnail: localThumbnail,
        isOriginal: isOriginal,
        duration: duration,
      );
    }
    return body;
  }

  Widget _buildVideoBubble(
    BuildContext context, {
    required Size size,
    required String coverUrl,
    required String videoUrl,
    required String localThumbnail,
    required bool isOriginal,
    required int duration,
  }) {
    // 构建封面 Widget：优先本地文件，回退网络
    Widget buildCoverWidget() {
      if (localThumbnail.isNotEmpty && File(localThumbnail).existsSync()) {
        return Image.file(
          File(localThumbnail),
          width: size.width,
          height: size.height,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) =>
              _buildVideoPlaceholder(),
        );
      } else if (coverUrl.isNotEmpty) {
        return Image.network(
          coverUrl,
          width: size.width,
          height: size.height,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) =>
              _buildVideoPlaceholder(),
        );
      }
      return _buildVideoPlaceholder();
    }

    return GestureDetector(
      onTap: () {
        if (videoUrl.isEmpty || !videoUrl.startsWith(RegExp(r'https?://'))) {
          Get.snackbar('提示'.tr, '视频地址无效'.tr, duration: const Duration(seconds: 1));
          return;
        }
        // 全屏播放视频 — 跳转到独立的视频播放器页面
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => VideoPlayerScreen(
              videoUrl: videoUrl,
              msgId: message.msgId,
              chatId: message.chatId,
            ),
          ),
        );
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 封面图
              buildCoverWidget(),
              // 居中播放按钮
              Center(
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.24),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withOpacity(0.72),
                      width: 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.14),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
              ),
              // 右下角时长
              if (duration > 0)
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.6),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      _formatDuration(duration),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
              if (isOriginal)
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: _buildQualityBadge('原视频'.tr),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQualityBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.62),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildVideoPlaceholder() {
    return Container(
      color: Colors.black.withOpacity(0.08),
      child: const Icon(Icons.videocam, size: 48, color: Colors.grey),
    );
  }

  // ---------- 5. file ----------
  Widget _buildFileContent(BuildContext context) {
    final data = _safeParseJson(message.content);
    final String fileName =
        data?['fileName'] as String? ?? data?['name'] as String? ?? '未知文件'.tr;
    final rawFileSize = data?['fileSize'] ?? data?['size'];
    final int fileSize = rawFileSize is int
        ? rawFileSize
        : (int.tryParse(rawFileSize?.toString() ?? '0') ?? 0);
    final String rawFileUrl =
        data?['fileUrl'] as String? ?? data?['url'] as String? ?? '';

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isMe
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    final iconColor = isMe ? Colors.white70 : Theme.of(context).hintColor;
    final subColor = isMe ? Colors.white70 : Theme.of(context).hintColor;

    return GestureDetector(
      onTap: () {
        // 下载并打开文件
        final fileUrl = FileDownloadUtil.buildFileUrl(rawFileUrl);
        if (fileUrl.isEmpty) {
          Get.snackbar('提示'.tr, '文件地址无效'.tr, duration: const Duration(seconds: 1));
          return;
        }
        FileDownloadUtil.downloadAndOpenWithDialog(context, fileUrl, fileName);
      },
      child: Container(
        width: 220,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isMe
              ? OkColors.primarySoft
              : (isDark ? Colors.grey[800] : Colors.grey[100]),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 文件图标（按文件类型区分）
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _getFileColor(fileName).withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                _getFileIcon(fileName),
                color: _getFileColor(fileName),
                size: 24,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    fileName,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _formatFileSize(fileSize),
                    style: TextStyle(color: subColor, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 根据文件扩展名返回对应图标
  IconData _getFileIcon(String fileName) {
    final ext = fileName.split('.').last.toLowerCase();
    switch (ext) {
      case 'pdf':
        return Icons.picture_as_pdf;
      case 'doc':
      case 'docx':
        return Icons.description;
      case 'xls':
      case 'xlsx':
        return Icons.table_chart;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow;
      case 'zip':
      case 'rar':
      case '7z':
        return Icons.folder_zip;
      case 'txt':
        return Icons.text_snippet;
      default:
        return Icons.insert_drive_file;
    }
  }

  /// 根据文件扩展名返回对应颜色
  Color _getFileColor(String fileName) {
    final ext = fileName.split('.').last.toLowerCase();
    switch (ext) {
      case 'pdf':
        return Colors.red;
      case 'doc':
      case 'docx':
        return Colors.blue;
      case 'xls':
      case 'xlsx':
        return Colors.green;
      case 'ppt':
      case 'pptx':
        return Colors.orange;
      case 'zip':
      case 'rar':
      case '7z':
        return OkColors.iconPurple;
      case 'txt':
        return Colors.teal;
      default:
        return Colors.grey;
    }
  }

  // ---------- 6. location ----------
  Widget _buildLocationContent() {
    final data = _safeParseJson(message.content);
    final String address = data?['address'] as String? ?? '未知位置'.tr;
    // content 里 lat/lng 可能是 num 也可能是 String，直接 as num? 会抛 _CastError 导致红屏；
    // 用 _toNumDouble 健壮解析（兼容 num/String/null），fix-chat-write-feedback §5 hotfix。
    final double? lat = _toNumDouble(data?['lat']);
    final double? lng = _toNumDouble(data?['lng']);

    return GestureDetector(
      onTap: () => _showLocationDetail(address, lat, lng),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 模拟地图占位
          Container(
            width: 200,
            height: 120,
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(8),
              ),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.green[200]!,
                  Colors.green[400]!,
                  Colors.blue[200]!,
                ],
              ),
            ),
            child: const Center(
              child: Icon(Icons.location_on, color: Colors.redAccent, size: 36),
            ),
          ),
          // 地址文字
          Container(
            width: 200,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isMe
                  ? OkColors.primary
                  : (Get.context != null
                        ? Theme.of(Get.context!).cardColor
                        : Colors.grey[100]),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(8),
              ),
            ),
            child: Text(
              address,
              style: TextStyle(
                color: isMe
                    ? Colors.white
                    : (Get.context != null
                          ? Theme.of(Get.context!).colorScheme.onSurface
                          : Colors.black87),
                fontSize: 13,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  /// 点击位置消息弹出地址 + 坐标详情（最小可交互闭环，REQ-FIX-001 §5）
  /// 用 showDialog 替代 Get.dialog：避免 GetX 路由依赖/owner 在某些状态未就绪
  /// 导致 "owner != null is not true" / 依赖不能为空 红屏。
  void _showLocationDetail(String address, double? lat, double? lng) {
    final ctx = Get.context;
    if (ctx == null) return; // 无有效 context，静默不弹（防 owner/依赖错红屏）
    final coord = (lat != null && lng != null)
        ? '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}'
        : '坐标缺失'.tr;
    showDialog<void>(
      context: ctx,
      builder: (_) => AlertDialog(
        title: Text('位置信息'.tr),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(address),
            const SizedBox(height: 8),
            Text(
              coord,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('关闭'.tr),
          ),
        ],
      ),
    );
  }

  /// 健壮解析 num/String/null -> double?（位置消息 lat/lng 可能是字符串，避免 as num? 抛 CastError 红屏）
  double? _toNumDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  // ---------- 7. emoji ----------
  Widget _buildEmojiContent() {
    final ctx = Get.context;
    return Text(
      '[表情]'.tr,
      style: TextStyle(
        fontSize: 40,
        color: ctx != null
            ? Theme.of(ctx).colorScheme.onSurface
            : Colors.black87,
      ),
    );
  }

  // ---------- 8. link ----------
  Widget _buildLinkContent() {
    final data = _safeParseJson(message.content);
    final String title = data?['title'] as String? ?? '';
    final String desc = data?['desc'] as String? ?? '';
    final String url = data?['url'] as String? ?? '';

    // 提取域名
    String domain = '';
    try {
      if (url.isNotEmpty) {
        final uri = Uri.parse(url);
        domain = uri.host;
      }
    } catch (_) {
      debug('链接域名解析失败，回退原文');
      domain = url;
    }

    final ctx = Get.context;
    final textColor = isMe
        ? Colors.white
        : (ctx != null ? Theme.of(ctx).colorScheme.onSurface : Colors.black87);
    final subColor = isMe
        ? Colors.white70
        : (ctx != null ? Theme.of(ctx).hintColor : Colors.grey[600]);

    return Container(
      width: 220,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isMe
            ? OkColors.primary
            : (ctx != null ? Theme.of(ctx).cardColor : Colors.grey[100]),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title.isNotEmpty)
            Text(
              title,
              style: TextStyle(
                color: textColor,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          if (desc.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              desc,
              style: TextStyle(color: subColor, fontSize: 13),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (domain.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.link, size: 12, color: subColor),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    domain,
                    style: TextStyle(color: subColor, fontSize: 11),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ---------- 9. mergeForward ----------
  Widget _buildMergeForwardContent(BuildContext context) {
    final data = _safeParseJson(message.content);
    final String title = data?['title'] as String? ?? '聊天记录'.tr;
    final int msgCount = (data?['msgCount'] is int)
        ? data!['msgCount'] as int
        : (int.tryParse(data?['msgCount']?.toString() ?? '0') ?? 0);
    final List<dynamic>? msgList = data?['messages'] as List<dynamic>?;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    // CH7W-055：卡片收发统一灰色——此前自己一侧用 OkColors.primarySoft（#EBF7F0
    // 选中行底色）+ 白字 + 无描边 → 浅底白字不可读，「透明很不明显」；
    // 微信语义：聊天记录卡片无论收发都是灰底卡片带灰框，一眼可辨。
    final cardColor = isDark ? Colors.grey[800] : Colors.grey[200];
    final textColor = Theme.of(context).colorScheme.onSurface;
    final subColor = Theme.of(context).hintColor;

    // 提取前几条消息的摘要（各类型显示真实形态，不泄漏原始 JSON）
    List<String> summaries = [];
    if (msgList != null) {
      for (int i = 0; i < msgList.length && i < 3; i++) {
        final msg = msgList[i];
        if (msg is Map<String, dynamic>) {
          summaries.add(mergeForwardItemSummary(msg));
        } else if (msg is Map) {
          summaries.add(
            mergeForwardItemSummary(Map<String, dynamic>.from(msg)),
          );
        }
      }
    }

    return GestureDetector(
      onTap: () {
        // 点击跳转到合并转发预览页面
        final List<Map<String, dynamic>> messages = [];
        if (msgList != null) {
          for (final msg in msgList) {
            if (msg is Map<String, dynamic>) {
              messages.add(msg);
            } else if (msg is Map) {
              messages.add(Map<String, dynamic>.from(msg));
            }
          }
        }
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => MergeForwardPreviewPage(messages: messages),
          ),
        );
      },
      child: Container(
        width: 220,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey[300]!, width: 0.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 标题行
            Row(
              children: [
                Icon(Icons.chat_bubble_outline, size: 14, color: subColor),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // 消息摘要（最多3条）
            ...summaries.map(
              (s) => Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  s,
                  style: TextStyle(color: subColor, fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(height: 4),
            // 底部：共N条消息
            Text(
              '共@n条消息'.trParams({'n': '$msgCount'}),
              style: TextStyle(color: subColor, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== 引用回复引用条（气泡内）====================

  Widget _buildReplyQuote() {
    final ctx = Get.context;
    final quoteColor = isMe
        ? Colors.white70
        : (ctx != null
              ? OkColors.primary.withOpacity(0.5)
              : OkColors.primary.withOpacity(0.5));
    final bgColor = isMe
        ? OkColors.primaryDeep
        : (ctx != null
              ? Theme.of(ctx).cardColor.withOpacity(0.7)
              : Colors.grey[100]);
    final textColor = isMe
        ? Colors.white70
        : (ctx != null ? Theme.of(ctx).hintColor : Colors.black54);
    final nameColor = isMe
        ? Colors.white
        : (ctx != null ? OkColors.primaryDeep : OkColors.primaryDeep);

    return GestureDetector(
      onTap: onReplyQuoteTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
          border: Border(left: BorderSide(color: quoteColor!, width: 3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // CH7W-006：标题行显示解析昵称（自己→「我」/群聊成员昵称/单聊对端昵称），
            // 不展示裸 userId；正文已带「昵称: 」前缀时剥离，避免与标题行重复。
            if (_replyQuoteName() != null)
              Text(
                _replyQuoteName()!,
                style: TextStyle(
                  fontSize: 11,
                  color: nameColor,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            const SizedBox(height: 2),
            Text(
              _replyQuoteBody(),
              style: TextStyle(fontSize: 12, color: textColor),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  /// 引用条标题行文本：优先用渲染端解析的昵称，未传则回退 replyToUser 原值。
  /// 服务端消息的 replyToUser 可能已是昵称（SDK 回填），原值可用；无则整行不显示。
  String? _replyQuoteName() {
    final raw = message.replyToUser;
    if (raw == null || raw.isEmpty) return null;
    if (replyToUserName != null && replyToUserName!.isNotEmpty) {
      return replyToUserName;
    }
    return raw;
  }

  /// 引用条正文：剥离发送端写入的「昵称: 」前缀（与标题行解析一致时），
  /// 保留摘要本体；剥离失败（旧消息/昵称不一致）原样显示。
  String _replyQuoteBody() {
    final body = message.replyToContent ?? '';
    final name = _replyQuoteName();
    if (name != null && name.isNotEmpty && body.startsWith('$name: ')) {
      return body.substring(name.length + 2);
    }
    return body;
  }

  // ==================== 消息信息行 ====================

  Widget _buildMessageInfo() {
    // CH7W-039：时间隐藏时仅保留状态行；对方消息无状态 → 整行不渲染
    if (!showTimestamp && !isMe) return const SizedBox.shrink();
    final ctx = Get.context;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showTimestamp)
          Text(
            _formatTime(message.timestamp),
            style: TextStyle(
              fontSize: 10,
              color: ctx != null ? Theme.of(ctx).hintColor : Colors.grey[600],
            ),
          ),
        if (isMe) ...[const SizedBox(width: 4), _buildMessageStatus()],
      ],
    );
  }

  // ==================== 消息状态 ✓/✓✓ ====================
  // ✓ = 已发送（对方未读）  ✓✓ = 对方已读  不用颜色区分

  Widget _buildMessageStatus() {
    // 发送失败 - 红时钟（照稿 .status 红时钟，点击重发；OkDelivState failed 态）
    if (message.status == MessageStatus.fail) {
      return OkDelivState(status: OkDelivStatus.failed, onTapFailed: onRetry);
    }
    // 群聊自己发的消息：始终展示已读人数（feat-group-read-count，钉钉模式），
    // readCount 未回填时按 0 展示（避免「对勾」与已读文案并存），点击进详情
    if (isGroupChat && isMe) {
      return GestureDetector(
        onTap: onReadDetailTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          // 热区放大：只有 10px 字号时几乎点不中，水平/垂直加 padding 后好点很多
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(
            // 分母排除发送者本人：服务端 readCount 已排除发送者（feat-group-read-count），
            // 若用全量 memberCount 会显示「2/3 已读」里那个未读的其实是自己。
            groupReadCountText(message.readCount ?? 0, (memberCount ?? 1) - 1),
            style: TextStyle(fontSize: 10, color: Colors.blue[400]),
          ),
        ),
      );
    }
    // 其余：接基座 OkDelivState（sending spinner → sent 灰单勾 → read 绿双勾，照稿 .deliv）
    return OkDelivState(status: mapMessageStatusToDeliv(message.status));
  }

  // ==================== 时间格式化 ====================

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final messageDate = DateTime(dateTime.year, dateTime.month, dateTime.day);

    if (messageDate == today) {
      // 今天，只显示时间
      return '${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}';
    } else if (messageDate == today.subtract(const Duration(days: 1))) {
      // 昨天
      return '昨天 @t'.trParams({
        't':
            '${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}',
      });
    } else {
      // 其他日期
      return '${dateTime.month}/${dateTime.day} ${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}';
    }
  }

  // ==================== 辅助方法 ====================

  /// CH7W-040：解析 contentJson 中的媒体宽高（容忍 int/num/String，服务端
  /// 字段类型可能变化，解析失败按无信息处理 → 兜底 200×200）。
  (int?, int?) _mediaSizeFromJson(Map<String, dynamic>? data) {
    if (data == null) return (null, null);
    return (_toIntOrNull(data['width']), _toIntOrNull(data['height']));
  }

  int? _toIntOrNull(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  /// 本地缩略图真实尺寸的异步解码缓存（key=本地路径，只解码一次）。
  static final Map<String, Future<Size>> _localMediaSizeFutures = {};

  /// 读本地图片真实宽高（decodeImageFromList 同族）；失败兜底 200×200。
  static Future<Size> _readLocalMediaSize(String path) {
    return _localMediaSizeFutures.putIfAbsent(path, () async {
      try {
        final bytes = await File(path).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        return Size(
          frame.image.width.toDouble(),
          frame.image.height.toDouble(),
        );
      } catch (_) {
        return const Size(200, 200);
      }
    });
  }

  /// 安全解析JSON
  Map<String, dynamic>? _safeParseJson(String? content) {
    if (content == null || content.isEmpty) return null;
    try {
      return jsonDecode(content);
    } catch (_) {
      debug('消息内容 JSON 解析失败，返回 null');
      return null;
    }
  }

  /// 格式化文件大小
  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// 格式化视频时长
  String _formatDuration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}
