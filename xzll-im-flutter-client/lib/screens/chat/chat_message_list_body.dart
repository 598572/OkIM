import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_merger.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_time_formatter.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/time_divider_policy.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/reaction_store.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_long_press.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/theme/theme_controller.dart';
import 'package:xzll_im_flutter_client/widgets/file/upload_progress_indicator.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// 消息列表本体（ChatView 的消息区）。
///
/// fix-client-ui-quality P0-2：根治 "Tried to build dirty widget in the wrong
/// build scope" 红屏。根因（web 证据）：Obx 的依赖注册表（_dependents/_owner）
/// 跟 ListView.builder 的 lazy Element 生命周期结构性错位——lazy element 在
/// 滚动中被 unmount/mount 时，Obx 的"当前 build scope"已切换，留下 dirty
/// element 在错误的 owner 里，触发红屏。
///
/// 方案：本组件为 StatefulWidget，State 内用 GetX `ever()` 显式监听
/// controller 的 Rx（Worker 与 Element 1:1，initState 注册、dispose 解），
/// Rx 变化 → setState → build 读 plain 变量。build 树内不再用 Obx 包
/// ListView（加载/上传指示器作为独立 Obx scope 不影响 ListView element）。
class ChatMessageListBody extends StatefulWidget {
  final ChatLogic controller;

  /// 长按消息回调（弹出上下文菜单）。
  final void Function(BuildContext context, ChatMessage message)
  onLongPressMessage;

  /// 点击引用回复条回调（滚动到被引用消息）。
  final void Function(ChatMessage message) onReplyQuoteTap;

  /// 多选模式下的点击切换选中回调（chat_view 传入 controller.toggleMessageSelection）。
  final void Function(ChatMessage message)? onTapMessage;

  /// 从消息中提取图片 URL（避免改 ChatView._extractImageUrl 可见性）。
  final String? Function(ChatMessage message) extractImageUrl;

  const ChatMessageListBody({
    super.key,
    required this.controller,
    required this.onLongPressMessage,
    required this.onReplyQuoteTap,
    required this.extractImageUrl,
    this.onTapMessage,
  });

  @override
  State<ChatMessageListBody> createState() => _ChatMessageListBodyState();
}

class _ChatMessageListBodyState extends State<ChatMessageListBody> {
  late final ChatLogic _controller;

  // plain 变量：build 仅读这些（不读 Rx），避免 lazy element 注册到 Obx scope。
  List<ChatMessage> _messages = const [];
  String _highlightedId = '';
  UserInfo? _targetUser;
  String? _myAvatarUrl;
  String _myUserId = '';
  bool _multiSelectMode = false;
  Set<String> _selectedIds = const {};
  Map<String, String> _reactions = const {};

  final List<Worker> _workers = [];

  @override
  void initState() {
    super.initState();
    _controller = widget.controller;
    // 首屏不调用 setState（build 之前直接赋值即可）
    _syncFromController(setStateIfNeeded: false);

    // ever() 的 Worker 与本 State 的 Element 1:1，dispose 时一并解，
    // 不再让 ListView 的 lazy element 卷入 Obx 依赖注册表。
    _workers.add(
      ever<List<ChatMessage>>(
        _controller.messages,
        (_) => _syncFromController(),
      ),
    );
    _workers.add(
      ever<String>(_controller.highlightedMsgId, (_) => _syncFromController()),
    );
    _workers.add(
      ever<UserInfo?>(_controller.targetUserInfo, (_) => _syncFromController()),
    );
    _workers.add(
      ever<dynamic>(_controller.appData.user, (_) => _syncFromController()),
    );
    _workers.add(
      ever<bool>(_controller.isMultiSelectMode, (_) => _syncFromController()),
    );
    _workers.add(
      ever<Set<String>>(
        _controller.selectedMsgIds,
        (_) => _syncFromController(),
      ),
    );
    // ch7d 照稿：表情回应（reaction）本地存储变化 → 重建列表渲染角标
    _workers.add(
      ever<Map<String, String>>(
        _controller.messageReactions,
        (_) => _syncFromController(),
      ),
    );

    // 换肤 D5：气泡皮肤/聊天背景变化 → setState 重建，气泡即时换色。
    // 沿用 ever() Worker 模式（Worker 与本 State Element 1:1），
    // 不在 ListView lazy element 上挂 Obx，避免重蹈 wrong-scope 红屏。
    if (Get.isRegistered<ThemeController>()) {
      final themeCtrl = Get.find<ThemeController>();
      _workers.add(
        ever<BubbleSkin>(themeCtrl.skin, (_) {
          if (mounted) setState(() {});
        }),
      );
      _workers.add(
        ever<ChatBg>(themeCtrl.bg, (_) {
          if (mounted) setState(() {});
        }),
      );
    }
  }

  @override
  void dispose() {
    for (final w in _workers) {
      w.dispose();
    }
    _workers.clear();
    super.dispose();
  }

  void _syncFromController({bool setStateIfNeeded = true}) {
    if (!mounted && setStateIfNeeded) return;
    final messages = List<ChatMessage>.from(_controller.messages);
    final highlightedId = _controller.highlightedMsgId.value;
    final targetUser = _controller.targetUserInfo.value;
    final myAvatarUrl = _controller.appData.user.value.avatar;
    final myUserId = _controller.appData.user.value.id;
    final reactions = Map<String, String>.from(_controller.messageReactions);

    if (!setStateIfNeeded) {
      _messages = messages;
      _highlightedId = highlightedId;
      _targetUser = targetUser;
      _myAvatarUrl = myAvatarUrl;
      _myUserId = myUserId;
      _multiSelectMode = _controller.isMultiSelectMode.value;
      _selectedIds = _controller.selectedMsgIds.toSet();
      _reactions = reactions;
      return;
    }

    setState(() {
      _messages = messages;
      _highlightedId = highlightedId;
      _targetUser = targetUser;
      _myAvatarUrl = myAvatarUrl;
      _myUserId = myUserId;
      _multiSelectMode = _controller.isMultiSelectMode.value;
      _selectedIds = _controller.selectedMsgIds.toSet();
      _reactions = reactions;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;

    // 收集当前聊天所有图片 URL（用于全屏预览切换）；build 内一次计算，
    // 不进 itemBuilder（避免每项重复计算）。
    final allImageUrls = _messages
        .where((m) => m.type == MessageType.image.code)
        .map(widget.extractImageUrl)
        .whereType<String>()
        .where((url) => url.isNotEmpty)
        .toList(growable: false);

    return Column(
      children: [
        // 上拉加载更多指示器（独立 Obx scope，不影响 ListView element）
        Obx(() {
          if (controller.isLoadingMore.value) {
            return const Padding(
              padding: EdgeInsets.all(8.0),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          return const SizedBox.shrink();
        }),
        // 文件上传进度指示器（独立 Obx scope）
        Obx(() {
          final uploadInfo = controller.currentUpload.value;
          if (uploadInfo != null) {
            return UploadProgressIndicator(
              progress: uploadInfo['progress'] as double,
              fileName: uploadInfo['fileName'] as String,
              onCancel: uploadInfo['onCancel'] as VoidCallback?,
            );
          }
          return const SizedBox.shrink();
        }),
        // 消息列表：itemBuilder 内只读 plain 变量，不读 Rx（根治 wrong scope）
        Expanded(
          child: RepaintBoundary(
            child: NotificationListener<ScrollNotification>(
              onNotification: (scrollNotification) {
                if (scrollNotification is ScrollEndNotification) {
                  final metrics = scrollNotification.metrics;
                  // reverse ListView：offset 0 = 底部（最新消息），顶部（更早历史）
                  // 在 maxScrollExtent。滚到顶部才触发加载更早消息。
                  if (metrics.pixels >= metrics.maxScrollExtent - 24 &&
                      !controller.isLoadingMore.value) {
                    // 包 PostFrameCallback：避免在通知回调里同步触发另一个 build/layout。
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      controller.loadMoreHistoryMessages();
                    });
                  }
                }
                return false;
              },
              child: ListView.builder(
                controller: controller.scrollController,
                // reverse：消息列表底部即最新，进群首帧直接展示最后消息，
                // 根治「先显示上段再跳底」的视觉闪动（feat-group-read-count-refresh）。
                reverse: true,
                // cacheExtent 800：跳转定位（搜索/收藏）靠估算 offset 先粗滚，
                // 目标消息需被 lazy build 后才能 ensureVisible 精确居中；
                // 默认 250px 缓存只容 ~3 条消息的估算误差，图片/长文本会话必触发
                // 「目标未 build → 静默跳过」——放宽缓存提高命中率。
                cacheExtent: 800,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _messages.length,
                itemBuilder: (context, index) {
                  // reverse ListView：index 0 在视觉底部，但 messages 是时间升序
                  // （最早在前），必须反转索引让最新消息落在底部。
                  final message = _messages[_messages.length - 1 - index];
                  final isMe = message.fromUserId == _myUserId;
                  final isHighlighted =
                      _highlightedId.isNotEmpty &&
                      (message.msgId == _highlightedId ||
                          message.clientMsgId == _highlightedId);
                  final isSelected =
                      _multiSelectMode &&
                      (_selectedIds.contains(message.msgId) ||
                          (message.clientMsgId.isNotEmpty &&
                              _selectedIds.contains(message.clientMsgId)));
                  // 时间分割线（照稿 .ok-msg-divider）：reverse 列表中「上一条（更早）」
                  // 是 index+1 对应的消息；相邻间隔 >5 分钟或跨天时在两消息间插入分割线。
                  final prevIdx = _messages.length - 2 - index;
                  final prev = prevIdx >= 0 ? _messages[prevIdx] : null;
                  final showDivider = TimeDividerPolicy.shouldShowDivider(
                    prev,
                    message,
                  );
                  // CH7W-039：气泡时间戳降噪——连续消息隐藏时间。
                  // NP-07：分割线已经标注了这一组的时间（如「17:42」），
                  // 气泡再显示同一时刻就是真机实锤的「17:42 / 17:42」重复——
                  // 对齐微信基准：时间只由分割线携带；仅列表最早一条
                  // （它上方没有分割线）由气泡携带时间。已读/失败状态行不受影响。
                  final showTimestamp = prev == null;
                  // 本地表情回应角标（照稿 .reaction，仅本地闭环；读 plain 变量不读 Rx）
                  final reactionKey = ReactionStore.key(
                    message.msgId,
                    message.clientMsgId,
                  );
                  final reaction = reactionKey == null
                      ? null
                      : _reactions[reactionKey];

                  // KeyedSubtree 的 GlobalKey 供搜索跳转精确居中定位（ensureVisible）；
                  // Container 保留原 ValueKey/高亮 Key，兼容既有测试与列表 diff。
                  return KeyedSubtree(
                    key: controller.messageAnchorKeys.putIfAbsent(
                      MessageMerger.mergeKey(message),
                      GlobalKey.new,
                    ),
                    child: Container(
                      key: isHighlighted
                          ? Key('chat_highlight_${message.msgId}')
                          : ValueKey('msg_${MessageMerger.mergeKey(message)}'),
                      // 跳转高亮：主色 soft 底 + 左侧主色竖条（设计系统一致，替代调试感黄底）
                      decoration: isHighlighted
                          ? const BoxDecoration(
                              color: OkColors.primarySoft,
                              border: Border(
                                left: BorderSide(
                                    color: OkColors.primary, width: 3),
                              ),
                            )
                          : (isSelected
                              ? BoxDecoration(
                                  color: Colors.blue.withValues(alpha: 0.08))
                              : null),
                      // 时间分割线在时间序上方（reverse 列表视觉也处于该消息上方）
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (showDivider) _buildTimeDivider(message),
                          // 长按 420ms 弹消息操作（照稿 wireBubbles pointerdown 420ms）
                          OkLongPress(
                            duration: const Duration(milliseconds: 420),
                            onLongPressStart: () {
                              if (_multiSelectMode) {
                                widget.onTapMessage?.call(message);
                              } else {
                                widget.onLongPressMessage(context, message);
                              }
                            },
                            onTap: _multiSelectMode
                                ? () => widget.onTapMessage?.call(message)
                                : null,
                            // 多选：吸收气泡内层手势（图片预览/视频播放/文件/位置/
                            // 合并转发等子组件 tap 仍会赢 arena 吞掉勾选），
                            // 点按勾选走本层 OkLongPress 的 onTap（IgnorePointer 外层）
                            child: IgnorePointer(
                              ignoring: _multiSelectMode,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  MessageBubble(
                                    message: message,
                                    isMe: isMe,
                                    onRetry: () =>
                                        controller.retryMessage(message),
                                    myAvatarUrl: _myAvatarUrl,
                                    otherAvatarUrl: controller.isGroupChat
                                        ? (message.fromAvatar?.isNotEmpty ==
                                                  true
                                              ? message.fromAvatar!
                                              : controller.getSenderAvatar(
                                                  message.fromUserId,
                                                ))
                                        : _targetUser?.headImage,
                                    otherDisplayName: controller.isGroupChat
                                        ? (message.fromNickname?.isNotEmpty ==
                                                  true
                                              ? message.fromNickname!
                                              : controller.getSenderName(
                                                  message.fromUserId,
                                                ))
                                        : (_targetUser?.userFullName ??
                                              _targetUser?.userName),
                                    // CH7W-006：引用条发送者名——本地构造消息 replyToUser 是裸
                                    // userId，按会话类型解析昵称；服务端回填的昵称直接用。
                                    replyToUserName:
                                        message.replyToUser?.isNotEmpty == true
                                        ? (RegExp(
                                                r'^\d+$',
                                              ).hasMatch(message.replyToUser!)
                                              ? controller.getSenderName(
                                                  message.replyToUser!,
                                                )
                                              : message.replyToUser!)
                                        : null,
                                    showSenderName: controller.isGroupChat,
                                    onReplyQuoteTap: () =>
                                        widget.onReplyQuoteTap(message),
                                    // M2：AI 回答卡依据 pill 点击跳原消息
                                    // （jumpToMessage 自带锚点拉取+includeAnchor）
                                    onCitationTap: (msgId) =>
                                        controller.jumpToMessage(msgId),
                                    allMediaUrls: allImageUrls,
                                    isGroupChat: controller.isGroupChat,
                                    memberCount:
                                        controller.conversation.memberCount,
                                    onReadDetailTap: () =>
                                        controller.openReadDetail(message),
                                    // 多选模式移除整泡 tap，避免内层赢 arena 吞掉勾选
                                    tapEnabled: !_multiSelectMode,
                                    showTimestamp: showTimestamp,
                                  ),
                                  // 多选模式：消息气泡外侧选中指示
                                  if (_multiSelectMode)
                                    Positioned(
                                      top: 2,
                                      right: isMe ? 2 : null,
                                      left: isMe ? null : 2,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? Colors.blue
                                              : Colors.white,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: isSelected
                                                ? Colors.blue
                                                : Colors.grey.shade400,
                                            width: 1.5,
                                          ),
                                        ),
                                        padding: const EdgeInsets.all(2),
                                        child: Icon(
                                          isSelected
                                              ? Icons.check
                                              : Icons.circle_outlined,
                                          size: 13,
                                          color: isSelected
                                              ? Colors.white
                                              : Colors.grey.shade500,
                                        ),
                                      ),
                                    ),
                                  // 表情回应角标（照稿 .reaction：胶囊白底描边，
                                  // 自己消息贴左下、对方消息贴右下）
                                  if (reaction != null)
                                    Positioned(
                                      bottom: -10,
                                      right: isMe ? null : 2,
                                      left: isMe ? 2 : null,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: OkColors.surface,
                                          border: Border.all(
                                            color: OkColors.divider,
                                            width: 0.5,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            OkRadius.pill,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black.withOpacity(
                                                0.1,
                                              ),
                                              blurRadius: 8,
                                              offset: const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Text(
                                          reaction,
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 时间分割线（照稿 .ok-msg-divider：居中 12px text-3 灰、上下 16 间距）
  Widget _buildTimeDivider(ChatMessage message) {
    return Container(
      key: ValueKey('msg_divider_${message.msgId}'),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: OkSpacing.s16),
      child: Text(
        MessageTimeFormatter.format(message.timestamp),
        style: const TextStyle(
          fontSize: 12,
          color: OkColors.textTertiary,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
